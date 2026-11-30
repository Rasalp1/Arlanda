import Foundation
import Darwin

/// Describes a detected running agent process.
public struct DetectedAgent: Equatable, Sendable {
    public let pid: pid_t
    public let name: String
    public let arguments: [String]
    public let cwd: String?

    public init(pid: pid_t, name: String, arguments: [String] = [], cwd: String? = nil) {
        self.pid = pid
        self.name = name
        self.arguments = arguments
        self.cwd = cwd
    }
}

/// Inspects live process trees for terminals to determine whether an AI coding agent is running.
public enum AgentProcessDetector {

    private struct AgentRule {
        let displayName: String
        /// Exact executable basenames (lowercased) that identify this agent.
        let executableNames: Set<String>
        /// Tokens matched against path components or script/package names when launched via a runtime (node, python, npx, etc.).
        let runtimeTokens: Set<String>
    }

    private static let runtimeExecutables: Set<String> = [
        "node", "nodejs", "bun", "deno",
        "npx", "pnpx", "pnpm", "yarn", "npm",
        "python", "python3", "python3.10", "python3.11", "python3.12", "python3.13",
        "uv", "uvx", "pipx",
        "ruby", "env"
    ]

    private static let knownAgents: [AgentRule] = [
        AgentRule(
            displayName: "Claude",
            executableNames: ["claude", "claude-code"],
            runtimeTokens: ["claude", "claude-code", "@anthropic-ai/claude-code"]
        ),
        AgentRule(
            displayName: "Codex",
            executableNames: ["codex"],
            runtimeTokens: ["codex", "@openai/codex"]
        ),
        AgentRule(
            displayName: "Gemini",
            executableNames: ["gemini", "gemini-cli"],
            runtimeTokens: ["gemini", "gemini-cli", "@google/gemini-cli"]
        ),
        AgentRule(
            displayName: "OpenCode",
            executableNames: ["opencode"],
            runtimeTokens: ["opencode", "opencode-ai"]
        ),
        AgentRule(
            displayName: "Aider",
            executableNames: ["aider", "aider-chat"],
            runtimeTokens: ["aider", "aider-chat"]
        ),
        AgentRule(
            displayName: "Cursor Agent",
            executableNames: ["cursor-agent"],
            runtimeTokens: ["cursor-agent"]
        ),
        AgentRule(
            displayName: "Amp",
            executableNames: ["amp"],
            runtimeTokens: ["amp", "@sourcegraph/amp"]
        ),
        AgentRule(
            displayName: "Goose",
            executableNames: ["goose"],
            runtimeTokens: ["goose"]
        ),
        AgentRule(
            displayName: "Cline",
            executableNames: ["cline"],
            runtimeTokens: ["cline"]
        ),
        AgentRule(
            displayName: "Copilot",
            executableNames: ["copilot", "github-copilot-cli"],
            runtimeTokens: ["copilot", "@github/copilot", "github-copilot-cli"]
        ),
        AgentRule(
            displayName: "Droid",
            executableNames: ["droid"],
            runtimeTokens: ["droid", "@factory/droid"]
        ),
        AgentRule(
            displayName: "Qwen Code",
            executableNames: ["qwen", "qwen-code"],
            runtimeTokens: ["qwen-code", "@qwen-code/qwen-code"]
        ),
        AgentRule(
            displayName: "Kiro",
            executableNames: ["kiro", "kiro-cli"],
            runtimeTokens: ["kiro-cli"]
        ),
        AgentRule(
            displayName: "OpenHands",
            executableNames: ["openhands"],
            runtimeTokens: ["openhands"]
        ),
        AgentRule(
            displayName: "Crush",
            executableNames: ["crush"],
            runtimeTokens: ["crush"]
        ),
        AgentRule(
            displayName: "Auggie",
            executableNames: ["auggie"],
            runtimeTokens: ["auggie", "@augmentcode/auggie"]
        ),
        AgentRule(
            displayName: "Pi",
            executableNames: ["pi"],
            runtimeTokens: ["pi-coding-agent", "@mariozechner/pi-coding-agent"]
        ),
        AgentRule(
            displayName: "Roo Code",
            executableNames: ["roo", "roocode"],
            runtimeTokens: ["roocode", "roo-code"]
        ),
        AgentRule(
            displayName: "Kilo Code",
            executableNames: ["kilo", "kilocode"],
            runtimeTokens: ["kilocode", "kilo-code"]
        ),
        AgentRule(
            displayName: "Antigravity",
            executableNames: ["agy", "antigravity"],
            runtimeTokens: ["antigravity"]
        ),
        AgentRule(
            displayName: "Plandex",
            executableNames: ["plandex"],
            runtimeTokens: ["plandex"]
        ),
        AgentRule(
            displayName: "SWE-agent",
            executableNames: ["swe-agent", "sweagent"],
            runtimeTokens: ["swe-agent", "sweagent"]
        ),
    ]

    // MARK: - Pure Matching

    /// Matches a single process's executable path and argument vector against known AI coding agents.
    /// Returns the human-readable agent name if matched, or `nil` otherwise.
    public static func matchAgent(executablePath: String?, arguments: [String]) -> String? {
        let execBasename = executablePath
            .map { (($0 as NSString).lastPathComponent).lowercased() }
            .flatMap { $0.isEmpty ? nil : $0 }
        let arg0Basename = arguments.first
            .map { (($0 as NSString).lastPathComponent).lowercased() }
            .flatMap { $0.isEmpty ? nil : $0 }

        // 1. Direct binary match on executable path or argv[0]
        for candidate in [execBasename, arg0Basename].compactMap({ $0 }) {
            let normalized = stripLeadingLoginDash(candidate)
            for rule in knownAgents where rule.executableNames.contains(normalized) {
                return rule.displayName
            }
        }

        // 2. Runtime/launcher match (e.g. `node /path/to/@anthropic-ai/claude-code/cli.js`, `python3 -m aider`, `npx @openai/codex`)
        let isRuntime = [execBasename, arg0Basename]
            .compactMap { $0.map(stripLeadingLoginDash) }
            .contains { runtimeExecutables.contains($0) }

        guard isRuntime, arguments.count > 1 else { return nil }

        let targetArg = extractRuntimeTargetArgument(from: Array(arguments.dropFirst()))
        guard let targetArg else { return nil }

        let lowerTarget = targetArg.lowercased()
        let cleanedTarget = stripVersionSuffix(from: lowerTarget)
        let pathComponents = lowerTarget
            .split(separator: "/")
            .map { stripVersionSuffix(from: String($0)) }
        let basename = pathComponents.last ?? cleanedTarget

        for rule in knownAgents {
            if rule.runtimeTokens.contains(cleanedTarget) || rule.runtimeTokens.contains(basename) {
                return rule.displayName
            }
            // Check scoped package names like `@anthropic-ai/claude-code` inside full paths
            for token in rule.runtimeTokens {
                if token.contains("/") {
                    if lowerTarget.contains("/\(token)/") || lowerTarget.hasSuffix("/\(token)") || cleanedTarget == token {
                        return rule.displayName
                    }
                } else if pathComponents.contains(token) {
                    return rule.displayName
                }
            }
        }

        return nil
    }

    private static func stripLeadingLoginDash(_ name: String) -> String {
        name.hasPrefix("-") ? String(name.dropFirst()) : name
    }

    /// Strips npm/uv version specifiers like `@latest` or `@1.2.3` while preserving leading `@scope/`.
    private static func stripVersionSuffix(from token: String) -> String {
        let searchStart = token.hasPrefix("@") ? token.index(after: token.startIndex) : token.startIndex
        if let atIdx = token[searchStart...].firstIndex(of: "@") {
            return String(token[..<atIdx])
        }
        return token
    }

    /// Finds the script path, module name, or package name passed to a runtime executable.
    private static func extractRuntimeTargetArgument(from args: [String]) -> String? {
        var i = 0
        while i < args.count {
            let arg = args[i]
            if arg == "--" {
                return (i + 1 < args.count) ? args[i + 1] : nil
            }
            // Handle `python -m aider`, `npx -y @openai/codex`, `npm exec ...`, `env FOO=bar claude`
            if arg == "-m" || arg == "--module" {
                return (i + 1 < args.count) ? args[i + 1] : nil
            }
            if arg == "exec" || arg == "run" || arg == "dlx" || arg == "x" {
                i += 1
                continue
            }
            if arg.hasPrefix("-") {
                // Skip common flags that take a separate value
                if ["-r", "--require", "--import", "--loader", "-p", "--package", "-C", "--dir", "--cwd"].contains(arg) {
                    i += 2
                } else {
                    i += 1
                }
                continue
            }
            // Skip `VAR=value` prefixes (e.g. via `env`)
            if arg.contains("=") && !arg.contains("/") {
                i += 1
                continue
            }
            return arg
        }
        return nil
    }

    // MARK: - Live Process Tree Inspection (macOS)

    /// Inspects `rootPid` and all of its live descendant processes, returning the first detected agent.
    public static func detectRunningAgent(rootPid: pid_t) -> DetectedAgent? {
        guard rootPid > 0 else { return nil }

        var visited: Set<pid_t> = []
        var queue: [pid_t] = [rootPid]
        var head = 0

        while head < queue.count {
            let pid = queue[head]
            head += 1
            guard !visited.contains(pid) else { continue }
            visited.insert(pid)

            if isLiveProcess(pid) {
                let execPath = executablePath(for: pid)
                let args = processArguments(for: pid)
                if let agentName = matchAgent(executablePath: execPath, arguments: args) {
                    let cwd = processWorkingDirectory(for: pid)
                    return DetectedAgent(pid: pid, name: agentName, arguments: args, cwd: cwd)
                }
            }

            let children = childPids(of: pid)
            for child in children where !visited.contains(child) {
                queue.append(child)
            }
        }

        return nil
    }

    private static func isLiveProcess(_ pid: pid_t) -> Bool {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.stride)
        let res = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size)
        guard res == size else { return false }
        // SZOMB (5) is a zombie process waiting to be reaped
        return info.pbi_status != 5
    }

    private static func childPids(of pid: pid_t) -> [pid_t] {
        var capacity = 64
        while capacity <= 4096 {
            var pids = [pid_t](repeating: 0, count: capacity)
            let byteCount = Int32(capacity * MemoryLayout<pid_t>.stride)
            let returnedBytes = pids.withUnsafeMutableBufferPointer { buf -> Int32 in
                proc_listchildpids(pid, buf.baseAddress, byteCount)
            }
            if returnedBytes <= 0 {
                return []
            }
            let count = Int(returnedBytes) / MemoryLayout<pid_t>.stride
            if count < capacity {
                return Array(pids.prefix(count)).filter { $0 > 0 }
            }
            capacity *= 2
        }
        return []
    }

    private static func executablePath(for pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(cString: buffer)
    }

    /// Returns the live current working directory of a running process via `PROC_PIDVNODEPATHINFO`.
    public static func processWorkingDirectory(for pid: pid_t) -> String? {
        guard pid > 0 else { return nil }
        var vnodeInfo = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.stride)
        let res = proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &vnodeInfo, size)
        guard res == size else { return nil }
        let path = withUnsafePointer(to: &vnodeInfo.pvi_cdir.vip_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { cStr in
                String(cString: cStr)
            }
        }
        return path.isEmpty ? nil : path
    }

    /// Reads the process's `argv` array via `sysctl(CTL_KERN, KERN_PROCARGS2, pid)`.
    public static func processArguments(for pid: pid_t) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size: size_t = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else {
            return []
        }

        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else {
            return []
        }

        let argc: Int32 = buffer.withUnsafeBytes { raw in
            raw.load(as: Int32.self)
        }
        guard argc > 0, argc < 4096 else { return [] }

        var index = MemoryLayout<Int32>.size

        // Skip exec_path C string
        while index < size && buffer[index] != 0 {
            index += 1
        }
        // Skip trailing NUL padding between exec_path and argv[0]
        while index < size && buffer[index] == 0 {
            index += 1
        }

        var args: [String] = []
        args.reserveCapacity(Int(argc))
        for _ in 0..<argc {
            guard index < size else { break }
            let start = index
            while index < size && buffer[index] != 0 {
                index += 1
            }
            if let str = String(bytes: buffer[start..<index], encoding: .utf8) {
                args.append(str)
            }
            index += 1 // skip NUL terminator
        }
        return args
    }
}
