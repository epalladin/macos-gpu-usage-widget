import Foundation

enum RefreshInterval: Int, CaseIterable {
    case ten = 10, thirty = 30, minute = 60, fiveMinutes = 300, manual = 0

    var label: String {
        switch self {
        case .ten: return "10 seconds"
        case .thirty: return "30 seconds"
        case .minute: return "1 minute"
        case .fiveMinutes: return "5 minutes"
        case .manual: return "Manual"
        }
    }

    func delay(failures: Int, collapsed: Bool) -> TimeInterval? {
        guard self != .manual else { return nil }
        let retries = [0, 30, 60, 120, 300, 600]
        return TimeInterval(max(rawValue, collapsed ? 300 : 0, retries[min(failures, retries.count - 1)]))
    }
}

struct NetworkState {
    let connected: Bool
    let interfaces: Set<String>

    func recovered(from previous: NetworkState?) -> Bool {
        guard connected, let previous else { return false }
        return !previous.connected || !interfaces.isSubset(of: previous.interfaces)
    }
}

// Use a private, short directory because Unix socket paths have a small length limit.
// Never attach to a user's interactive SSH master or change their SSH configuration.
final class SSHConnections {
    private let directory: String?
    private var paths = [String: String]()

    init() {
        var template = Array("/tmp/gpu-memory.XXXXXXXX".utf8CString)
        directory = mkdtemp(&template).map { String(cString: $0) }
    }

    func socket(for host: String) -> String? {
        guard let directory else { return nil }
        if let existing = paths[host] { return existing }
        let path = directory + "/" + UUID().uuidString
        paths[host] = path
        return path
    }

    func discard(_ host: String) {
        guard let path = paths.removeValue(forKey: host) else { return }
        guard FileManager.default.fileExists(atPath: path) else { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
        // A control command uses only the local socket, without resolving the alias.
        process.arguments = ["-F", "/dev/null", "-S", path, "-O", "exit", "localhost"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
            if process.isRunning { process.terminate() }
        }
    }

    func close() {
        for host in Array(paths.keys) { discard(host) }
    }

    func shutdown() {
        close()
        if let directory {
            // Masters normally unlink their sockets on exit. Never remove a live socket.
            for _ in 0..<20 {
                if rmdir(directory) == 0 { break }
                usleep(10000)
            }
        }
    }
}
