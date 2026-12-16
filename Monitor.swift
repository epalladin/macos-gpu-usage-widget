import Foundation
import Combine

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

func query(_ host: String) -> Reading {
    let process = Process(), output = Pipe(), errors = Pipe()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
    process.arguments = ["-nT", "-oBatchMode=yes", "-oStrictHostKeyChecking=yes", "-oClearAllForwardings=yes",
                         "-oRemoteCommand=none", "-oConnectTimeout=8", "-oForwardAgent=no", "-oForwardX11=no",
                         "-oPermitLocalCommand=no", "--", host,
                         "nvidia-smi --query-gpu=index,name,memory.used,memory.total --format=csv,noheader,nounits"]
    process.standardOutput = output
    process.standardError = errors
    do { try process.run() } catch { return Reading(error: error.localizedDescription) }
    DispatchQueue.global().asyncAfter(deadline: .now() + 18) {
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
    }
    process.waitUntilExit()
    let message = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    let lines = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).split(whereSeparator: \.isNewline)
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
    @Published var hosts = UserDefaults.standard.stringArray(forKey: "hosts") ?? initialHosts
    @Published var readings = [String: Reading]()
    @Published var busy = Set<String>()
    private let queue: OperationQueue = {
        let q = OperationQueue()
        q.maxConcurrentOperationCount = 5
        return q
    }()
    func refresh() {
        for host in hosts where busy.insert(host).inserted {
            queue.addOperation {
                let reading = query(host)
                DispatchQueue.main.async {
                    self.busy.remove(host)
                    if self.hosts.contains(host) { self.readings[host] = reading }
                }
            }
        }
    }
    func save(_ selection: [String]) {
        hosts = selection
        UserDefaults.standard.set(selection, forKey: "hosts")
        readings = readings.filter { selection.contains($0.key) }
        refresh()
    }
}
