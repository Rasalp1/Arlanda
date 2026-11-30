import Foundation
import Darwin
import ArlandaIPC

enum CLIError: LocalizedError {
    case usage(String)
    case connectionFailed(String)
    case serverError(String)

    var errorDescription: String? {
        switch self {
        case .usage(let msg): return msg
        case .connectionFailed(let msg): return msg
        case .serverError(let msg): return msg
        }
    }
}

func sendIPCRequest(_ request: IPCRequest) throws -> IPCResponse {
    let socketPath = IPCSocketConfig.socketPath
    let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else {
        throw CLIError.connectionFailed("Failed to create Unix socket.")
    }
    defer { Darwin.close(fd) }

    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
    _ = withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
        ptr.withMemoryRebound(to: CChar.self, capacity: maxLen) { cStr in
            strncpy(cStr, socketPath, maxLen - 1)
        }
    }

    let connectResult = withUnsafePointer(to: &addr) { ptr in
        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
            Darwin.connect(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
        }
    }
    guard connectResult == 0 else {
        throw CLIError.connectionFailed("Could not connect to Arlanda (\(socketPath)). Is Arlanda running?")
    }

    var payload = try JSONEncoder().encode(request)
    payload.append(0x0A)
    try payload.withUnsafeBytes { raw in
        guard let base = raw.baseAddress else { return }
        var written = 0
        while written < payload.count {
            let w = Darwin.write(fd, base.advanced(by: written), payload.count - written)
            if w <= 0 {
                throw CLIError.connectionFailed("Failed to send request to Arlanda.")
            }
            written += w
        }
    }

    var responseData = Data()
    var buffer = [UInt8](repeating: 0, count: 4096)
    while true {
        let n = Darwin.read(fd, &buffer, buffer.count)
        if n <= 0 { break }
        responseData.append(buffer, count: n)
        if buffer[0..<n].contains(0x0A) { break }
    }

    let trimmed = String(decoding: responseData, as: UTF8.self)
        .trimmingCharacters(in: .whitespacesAndNewlines)
    guard let data = trimmed.data(using: .utf8), !data.isEmpty else {
        throw CLIError.serverError("Empty response from Arlanda.")
    }
    return try JSONDecoder().decode(IPCResponse.self, from: data)
}

func printHelp() {
    let text = """
    arlanda — local CLI for Arlanda multi-terminal visualiser

    USAGE:
      arlanda spawn [--title <name>] [--cwd <dir>] [--cmd <command>]
      arlanda status [id] <active|waiting|idle|done|error|auto>
      arlanda rename [id] <title>
      arlanda focus [id]
      arlanda close [id]
      arlanda list [--json]

    NOTES:
      • `spawn` defaults `--cwd` to your current working directory and prints the new terminal ID.
      • Inside an Arlanda terminal, `$ARLANDA_TERMINAL_ID` is set automatically, so `id` can be omitted.
      • Use `status auto` to clear a manual override and return to automatic activity heuristics.
    """
    print(text)
}

func resolveID(_ explicit: String?) throws -> String {
    if let explicit, !explicit.isEmpty {
        return explicit
    }
    if let envID = ProcessInfo.processInfo.environment["ARLANDA_TERMINAL_ID"], !envID.isEmpty {
        return envID
    }
    throw CLIError.usage("Missing terminal ID (pass an ID or run inside an Arlanda terminal).")
}

func run() throws {
    let args = Array(CommandLine.arguments.dropFirst())
    guard let subcommand = args.first else {
        printHelp()
        return
    }

    let rest = Array(args.dropFirst())

    switch subcommand {
    case "-h", "--help", "help":
        printHelp()

    case "spawn":
        var title: String?
        var cwd: String = FileManager.default.currentDirectoryPath
        var cmd: String?

        var i = 0
        while i < rest.count {
            let arg = rest[i]
            switch arg {
            case "--title", "-t":
                i += 1
                guard i < rest.count else { throw CLIError.usage("Missing value for \(arg)") }
                title = rest[i]
            case "--cwd", "-d":
                i += 1
                guard i < rest.count else { throw CLIError.usage("Missing value for \(arg)") }
                cwd = (rest[i] as NSString).expandingTildeInPath
            case "--cmd", "-c":
                i += 1
                guard i < rest.count else { throw CLIError.usage("Missing value for \(arg)") }
                cmd = rest[i]
            default:
                if cmd == nil {
                    cmd = arg
                } else {
                    cmd = (cmd ?? "") + " " + arg
                }
            }
            i += 1
        }

        let response = try sendIPCRequest(IPCRequest(
            command: .spawn,
            title: title,
            cwd: cwd,
            cmd: cmd
        ))
        guard response.ok else {
            throw CLIError.serverError(response.error ?? "Failed to spawn terminal.")
        }
        if let id = response.id {
            print(id)
        }

    case "status":
        let id: String
        let statusArg: String
        if rest.count == 1 {
            id = try resolveID(nil)
            statusArg = rest[0]
        } else if rest.count >= 2 {
            id = rest[0]
            statusArg = rest[1]
        } else {
            throw CLIError.usage("Usage: arlanda status [id] <active|waiting|idle|done|error|auto>")
        }

        let request: IPCRequest
        if statusArg.lowercased() == "auto" {
            request = IPCRequest(command: .status, id: id, clearOverride: true)
        } else {
            let normalized = statusArg.lowercased() == "running" ? "active" : statusArg.lowercased()
            guard let parsed = TerminalStatus(rawValue: normalized) else {
                throw CLIError.usage("Invalid status '\(statusArg)'. Expected: active, waiting, idle, done, error, or auto.")
            }
            request = IPCRequest(command: .status, id: id, status: parsed)
        }

        let response = try sendIPCRequest(request)
        guard response.ok else {
            throw CLIError.serverError(response.error ?? "Failed to update status.")
        }

    case "rename":
        let id: String
        let title: String
        if rest.count == 1 {
            id = try resolveID(nil)
            title = rest[0]
        } else if rest.count >= 2 {
            id = rest[0]
            title = rest.dropFirst().joined(separator: " ")
        } else {
            throw CLIError.usage("Usage: arlanda rename [id] <title>")
        }
        let response = try sendIPCRequest(IPCRequest(command: .rename, id: id, title: title))
        guard response.ok else {
            throw CLIError.serverError(response.error ?? "Failed to rename terminal.")
        }

    case "focus":
        let id = try resolveID(rest.first)
        let response = try sendIPCRequest(IPCRequest(command: .focus, id: id))
        guard response.ok else {
            throw CLIError.serverError(response.error ?? "Failed to focus terminal.")
        }

    case "close":
        let id = try resolveID(rest.first)
        let response = try sendIPCRequest(IPCRequest(command: .close, id: id))
        guard response.ok else {
            throw CLIError.serverError(response.error ?? "Failed to close terminal.")
        }

    case "list", "ls":
        let asJSON = rest.contains("--json")
        let response = try sendIPCRequest(IPCRequest(command: .list))
        guard response.ok else {
            throw CLIError.serverError(response.error ?? "Failed to list terminals.")
        }
        let terminals = response.terminals ?? []
        if asJSON {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(terminals)
            print(String(decoding: data, as: UTF8.self))
        } else if terminals.isEmpty {
            print("No active terminals.")
        } else {
            for t in terminals {
                let focusMark = t.isFocused ? "*" : " "
                let exitStr = t.exitCode.map { " (exit \($0))" } ?? ""
                print("\(focusMark) [\(t.index)] \(t.id)  \(t.status.rawValue.padding(toLength: 7, withPad: " ", startingAt: 0))  \(t.title)\(exitStr)  \(t.cwd)")
            }
        }

    default:
        throw CLIError.usage("Unknown command '\(subcommand)'. Run `arlanda --help` for usage.")
    }
}

do {
    try run()
} catch {
    fputs("error: \(error.localizedDescription)\n", stderr)
    exit(1)
}
