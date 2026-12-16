import Foundation
import Combine
import Network

let initialHosts: [String] = []

func aliases(_ path: String = NSHomeDirectory() + "/.ssh/config", depth: Int = 0) -> [String] {
    guard depth < 16, let file = try? String(contentsOfFile: path, encoding: .utf8) else { return [] }
    var names = Set<String>()
    for line in file.components(separatedBy: .newlines) {
        let tokens = line.prefix { $0 != "#" }.split { $0.isWhitespace || $0 == "=" }
        let args = tokens.dropFirst().map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: "\"'")) }
        switch tokens.first?.lowercased() {
        case "host":
            for name in args where !name.isEmpty && !name.hasPrefix("-") && name.rangeOfCharacter(from: CharacterSet(charactersIn: "*?!")) == nil {
                names.insert(name)
            }
        case "include":
            for arg in args {
                let pattern = (arg as NSString).expandingTildeInPath
                var matches = glob_t()
                defer { globfree(&matches) }
                if glob(pattern.hasPrefix("/") ? pattern : NSHomeDirectory() + "/.ssh/" + pattern, 0, nil, &matches) == 0 {
                    for i in 0..<matches.gl_pathc {
                        names.formUnion(aliases(String(cString: matches.gl_pathv[i]!), depth: depth + 1))
                    }
                }
            }
        default: break
        }
    }
    return names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
}

struct GPU {
    let index: Int
    let model: String
    let used, total: Double
    var fraction: Double { used / total }
    init?(_ line: Substring) {
        let parts = line.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 4, let id = Int(parts[0]), let u = Double(parts[2]), let t = Double(parts[3]),
              t.isFinite, t > 0, u >= 0, u <= t else { return nil }
        index = id
        model = parts[1].replacingOccurrences(of: "NVIDIA ", with: "")
        used = u
        total = t
    }
}

struct Reading {
    var cards: [GPU] = []
    var error: String?
    let time = Date()
}

func query(_ host: String, socket: String? = nil) -> Reading {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
    var options = ["-nT", "-oBatchMode=yes", "-oStrictHostKeyChecking=yes", "-oClearAllForwardings=yes",
                   "-oRemoteCommand=none", "-oConnectTimeout=8", "-oForwardAgent=no", "-oForwardX11=no",
                   "-oPermitLocalCommand=no", "-oConnectionAttempts=1"]
    if let socket {
        options += ["-S", socket, "-oControlMaster=auto", "-oControlPersist=360",
                    "-oServerAliveInterval=60", "-oServerAliveCountMax=1"]
    } else {
        options += ["-S", "none", "-oControlMaster=no", "-oControlPersist=no"]
    }
    process.arguments = options + ["--", host,
        "nvidia-smi --query-gpu=index,name,memory.used,memory.total --format=csv,noheader,nounits"]
    // An SSH master can inherit stderr. Anonymous files avoid waiting for pipe EOF
    // and prevent a verbose SSH configuration from filling a pipe before exit.
    guard let output = tmpfile() else { return Reading(error: "Cannot capture GPU readings") }
    defer { fclose(output) }
    guard let errors = tmpfile() else { return Reading(error: "Cannot capture SSH errors") }
    defer { fclose(errors) }
    process.standardOutput = FileHandle(fileDescriptor: fileno(output), closeOnDealloc: false)
    process.standardError = FileHandle(fileDescriptor: fileno(errors), closeOnDealloc: false)
    func read(_ file: UnsafeMutablePointer<FILE>) -> String {
        var bytes = [UInt8](repeating: 0, count: 65536)
        let count = pread(fileno(file), &bytes, bytes.count, 0)
        return String(decoding: bytes.prefix(max(0, count)), as: UTF8.self)
    }
    do { try process.run() } catch { return Reading(error: error.localizedDescription) }
    let timeout = DispatchWorkItem {
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
    }
    DispatchQueue.global().asyncAfter(deadline: .now() + 18, execute: timeout)
    process.waitUntilExit()
    timeout.cancel()
    let message = read(errors)
    let lines = read(output).split(whereSeparator: \.isNewline)
    let cards = lines.compactMap(GPU.init)
    guard process.terminationStatus == 0 else {
        return Reading(error: process.terminationReason == .uncaughtSignal ? "Connection timed out" :
            message.split(whereSeparator: \.isNewline).last.map(String.init) ?? "SSH or nvidia-smi failed")
    }
    guard !cards.isEmpty, cards.count == lines.count else { return Reading(error: "No valid GPU readings from nvidia-smi") }
    return Reading(cards: cards)
}

final class Monitor: ObservableObject {
    @Published var editing = false
    @Published var choices = [String]()
    @Published var selection = [String]()
    @Published var search = ""
    @Published private(set) var hosts: [String]
    @Published private(set) var readings = [String: Reading]()
    @Published private(set) var busy = Set<String>()
    @Published private(set) var interval: RefreshInterval
    @Published private(set) var collapsed = false
    private var failures = [String: Int]()
    private var requested = Set<String>()
    private var timer: Timer?
    private let connections = SSHConnections()
    private let network = NWPathMonitor()
    private var lastNetwork: NetworkState?
    private var recovery: DispatchWorkItem?
    private var stopped = false
    private let defaults: UserDefaults
    private let fetch: (String, String?) -> Reading

    init(defaults: UserDefaults = .standard, fetch: @escaping (String, String?) -> Reading = query) {
        self.defaults = defaults
        self.fetch = fetch
        hosts = defaults.stringArray(forKey: "hosts") ?? initialHosts
        interval = RefreshInterval(rawValue: defaults.object(forKey: "refreshSeconds") as? Int ?? 30) ?? .thirty
    }

    func start() {
        network.pathUpdateHandler = { [weak self] path in
            let state = NetworkState(connected: path.status == .satisfied,
                                     interfaces: Set(path.availableInterfaces.map(\.name)))
            DispatchQueue.main.async { self?.networkChanged(state) }
        }
        network.start(queue: DispatchQueue(label: "GPU Memory network"))
        schedule()
    }

    func stop() {
        stopped = true
        network.cancel()
        recovery?.cancel()
        timer?.invalidate()
        connections.shutdown()
    }

    func networkChanged(_ state: NetworkState) {
        defer { lastNetwork = state }
        guard !stopped else { return }
        if !state.connected { recovery?.cancel() }
        guard state.recovered(from: lastNetwork), interval != .manual else { return }
        // Give the VPN time to install its routes and coalesce interface changes.
        recovery?.cancel()
        let retry = DispatchWorkItem { [weak self] in
            guard let self, self.interval != .manual, !self.collapsed else { return }
            self.requested.formUnion(self.failures.keys.filter { !self.busy.contains($0) })
            self.schedule()
        }
        recovery = retry
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: retry)
    }

    func setInterval(_ value: RefreshInterval) {
        interval = value
        defaults.set(value.rawValue, forKey: "refreshSeconds")
        if value == .manual {
            requested.removeAll()
            recovery?.cancel()
            for host in hosts where !busy.contains(host) { connections.discard(host) }
        }
        schedule()
    }

    func setCollapsed(_ value: Bool) {
        guard collapsed != value else { return }
        collapsed = value
        schedule()
    }

    func nextPoll(_ host: String) -> Date? {
        guard let delay = interval.delay(failures: failures[host, default: 0], collapsed: collapsed) else { return nil }
        return readings[host]?.time.addingTimeInterval(delay) ?? .distantPast
    }

    func refresh() {
        requested.formUnion(hosts.filter { !busy.contains($0) })
        schedule()
    }

    // One timer for the next due host. Never queue more than five SSH processes.
    private func schedule() {
        timer?.invalidate()
        guard !stopped else { return }
        let now = Date()
        var wake: Date?
        for host in hosts where !busy.contains(host) {
            guard busy.count < 5 else { break }
            let forced = requested.remove(host) != nil
            guard let due = forced ? now : nextPoll(host) else { continue }
            if due > now {
                wake = min(wake ?? due, due)
                continue
            }
            busy.insert(host)
            let socket = interval == .manual ? nil : connections.socket(for: host)
            DispatchQueue.global(qos: .utility).async { [weak self, fetch] in
                let result = fetch(host, socket)
                DispatchQueue.main.async { self?.finished(host, result) }
            }
        }
        if let wake {
            let next = Timer(timeInterval: max(0.1, wake.timeIntervalSinceNow), repeats: false) { [weak self] _ in
                self?.schedule()
            }
            next.tolerance = 0.5
            RunLoop.main.add(next, forMode: .common)
            timer = next
        }
    }

    private func finished(_ host: String, _ reading: Reading) {
        busy.remove(host)
        if stopped || interval == .manual || !hosts.contains(host) || reading.error != nil {
            connections.discard(host)
        }
        if hosts.contains(host) {
            readings[host] = reading
            if reading.error != nil { failures[host, default: 0] += 1 }
            else { failures.removeValue(forKey: host) }
        }
        schedule()
    }

    func save(_ selection: [String]) {
        for host in hosts where !selection.contains(host) && !busy.contains(host) { connections.discard(host) }
        hosts = selection
        defaults.set(selection, forKey: "hosts")
        readings = readings.filter { selection.contains($0.key) }
        failures = failures.filter { selection.contains($0.key) }
        requested.formIntersection(selection)
        schedule()
    }
}
