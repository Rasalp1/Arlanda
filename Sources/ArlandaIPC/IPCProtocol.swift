import Foundation
import Darwin

public enum TerminalStatus: String, Codable, CaseIterable, Sendable {
    case active
    case waiting
    case idle
    case done
    case error

    public var label: String {
        switch self {
        case .active: return "Running"
        case .waiting: return "Needs Input"
        case .idle: return "Idle"
        case .done: return "Done"
        case .error: return "Error"
        }
    }
}

public enum IPCCommand: String, Codable, Sendable {
    case spawn
    case status
    case close
    case list
    case focus
    case rename
}

public struct IPCRequest: Codable, Sendable {
    public var command: IPCCommand
    public var id: String?
    public var title: String?
    public var cwd: String?
    public var cmd: String?
    public var status: TerminalStatus?
    public var clearOverride: Bool?

    public init(
        command: IPCCommand,
        id: String? = nil,
        title: String? = nil,
        cwd: String? = nil,
        cmd: String? = nil,
        status: TerminalStatus? = nil,
        clearOverride: Bool? = nil
    ) {
        self.command = command
        self.id = id
        self.title = title
        self.cwd = cwd
        self.cmd = cmd
        self.status = status
        self.clearOverride = clearOverride
    }
}

public struct TerminalInfo: Codable, Sendable {
    public var id: String
    public var index: Int
    public var title: String
    public var cwd: String
    public var command: String?
    public var status: TerminalStatus
    public var exitCode: Int32?
    public var isFocused: Bool

    public init(
        id: String,
        index: Int,
        title: String,
        cwd: String,
        command: String?,
        status: TerminalStatus,
        exitCode: Int32?,
        isFocused: Bool
    ) {
        self.id = id
        self.index = index
        self.title = title
        self.cwd = cwd
        self.command = command
        self.status = status
        self.exitCode = exitCode
        self.isFocused = isFocused
    }
}

public struct IPCResponse: Codable, Sendable {
    public var ok: Bool
    public var error: String?
    public var id: String?
    public var terminals: [TerminalInfo]?

    public init(ok: Bool, error: String? = nil, id: String? = nil, terminals: [TerminalInfo]? = nil) {
        self.ok = ok
        self.error = error
        self.id = id
        self.terminals = terminals
    }
}

public enum IPCSocketConfig {
    public static var socketPath: String {
        if let custom = ProcessInfo.processInfo.environment["ARLANDA_SOCKET"], !custom.isEmpty {
            return custom
        }
        let uid = getuid()
        return "/tmp/arlanda-\(uid).sock"
    }

    /// True when a live server is accepting connections; false for a missing or stale socket file.
    public static func isListening(at path: String) -> Bool {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        guard path.utf8.count < maxLen else { return false }
        _ = withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: maxLen) { cStr in
                strncpy(cStr, path, maxLen - 1)
            }
        }

        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { Darwin.close(fd) }
        return withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        } == 0
    }
}

/// Computes balanced grid rows for a given count of terminals:
/// - 1...4: single horizontal row of N columns
/// - 5+: balanced cols = ceil(sqrt(n)), rows = ceil(n / cols), with the last row stretching to fill width.
public struct GridLayoutCalculator {
    public static func rowDistribution(count: Int) -> [Int] {
        guard count > 0 else { return [] }
        if count <= 4 {
            return [count]
        }
        let cols = Int(ceil(sqrt(Double(count))))
        let rows = Int(ceil(Double(count) / Double(cols)))
        var distribution: [Int] = []
        var remaining = count
        for rowIndex in 0..<rows {
            let rowsLeft = rows - rowIndex
            if rowIndex < rows - 1 {
                let take = min(cols, remaining - (rowsLeft - 1))
                distribution.append(take)
                remaining -= take
            } else {
                distribution.append(remaining)
            }
        }
        return distribution
    }
}
