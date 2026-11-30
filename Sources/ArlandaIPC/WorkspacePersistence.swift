import Foundation
import Darwin

/// Captures how to resume an agent session (such as Claude Code) after Arlanda restarts.
public struct PersistedAgentSession: Codable, Equatable, Sendable {
    public var agentName: String
    public var sessionId: String?
    public var resumeCommand: String

    public init(agentName: String, sessionId: String?, resumeCommand: String) {
        self.agentName = agentName
        self.sessionId = sessionId
        self.resumeCommand = resumeCommand
    }
}

/// Serializable snapshot of a single terminal card.
public struct PersistedTerminalSession: Codable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var hasCustomTitle: Bool
    public var cwd: String
    public var initialCommand: String?
    public var savedScrollback: String?
    public var resumableAgent: PersistedAgentSession?

    public init(
        id: String,
        title: String,
        hasCustomTitle: Bool,
        cwd: String,
        initialCommand: String? = nil,
        savedScrollback: String? = nil,
        resumableAgent: PersistedAgentSession? = nil
    ) {
        self.id = id
        self.title = title
        self.hasCustomTitle = hasCustomTitle
        self.cwd = cwd
        self.initialCommand = initialCommand
        self.savedScrollback = savedScrollback
        self.resumableAgent = resumableAgent
    }
}

/// Serializable snapshot of the entire Arlanda workspace.
public struct WorkspaceSnapshot: Codable, Equatable, Sendable {
    public var version: Int
    public var savedAt: Date
    public var focusedSessionID: String?
    public var zoomScale: Double
    public var sessions: [PersistedTerminalSession]

    public init(
        version: Int = 1,
        savedAt: Date = Date(),
        focusedSessionID: String? = nil,
        zoomScale: Double = 1.0,
        sessions: [PersistedTerminalSession]
    ) {
        self.version = version
        self.savedAt = savedAt
        self.focusedSessionID = focusedSessionID
        self.zoomScale = zoomScale
        self.sessions = sessions
    }
}

/// Resolves active Claude Code session IDs so they can be resumed with `claude --resume <id>`
/// (or `claude --continue` as fallback) when Arlanda reopens.
public enum ClaudeSessionResolver {
    private struct LiveSessionFile: Decodable {
        let pid: Int32?
        let sessionId: String?
        let cwd: String?
    }

    /// Resolves a resumable Claude session for a detected `Claude` process.
    ///
    /// Resolution priority:
    /// 1. Explicit `--resume <id>` / `-r <id>` / `--session-id <id>` in `agent.arguments`
    /// 2. Live PID file at `<claudeDir>/sessions/<pid>.json`
    /// 3. Most recently modified `<uuid>.jsonl` in `<claudeDir>/projects/<encoded-cwd>/`
    /// 4. Fallback to `claude --continue`
    public static func resolve(
        agent: DetectedAgent,
        fallbackCwd: String,
        claudeDir: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude"),
        excludingSessionIDs: Set<String> = []
    ) -> PersistedAgentSession {
        let effectiveCwd = agent.cwd ?? fallbackCwd

        // 1. Explicit CLI flag
        if let argSessionID = extractSessionID(fromArguments: agent.arguments) {
            return PersistedAgentSession(
                agentName: "Claude",
                sessionId: argSessionID,
                resumeCommand: buildResumeCommand(sessionId: argSessionID)
            )
        }

        // 2. Live PID session file (~/.claude/sessions/<pid>.json)
        if let pidSessionID = readLiveSessionID(pid: agent.pid, claudeDir: claudeDir) {
            return PersistedAgentSession(
                agentName: "Claude",
                sessionId: pidSessionID,
                resumeCommand: buildResumeCommand(sessionId: pidSessionID)
            )
        }

        // 3. Most recently modified project JSONL file (~/.claude/projects/<encoded-cwd>/<uuid>.jsonl)
        if let projectSessionID = findLatestProjectSessionID(
            cwd: effectiveCwd,
            claudeDir: claudeDir,
            excluding: excludingSessionIDs
        ) {
            return PersistedAgentSession(
                agentName: "Claude",
                sessionId: projectSessionID,
                resumeCommand: buildResumeCommand(sessionId: projectSessionID)
            )
        }

        // 4. Fallback to `claude --continue`
        return PersistedAgentSession(
            agentName: "Claude",
            sessionId: nil,
            resumeCommand: buildResumeCommand(sessionId: nil)
        )
    }

    public static func buildResumeCommand(sessionId: String?) -> String {
        if let sessionId, !sessionId.isEmpty {
            return "claude --resume \(shellSingleQuote(sessionId))"
        }
        return "claude --continue"
    }

    /// Builds a shell command that runs the persisted agent resume command and then drops into
    /// an interactive login shell when the agent exits, so the terminal stays usable afterwards.
    public static func buildResumeShellCommand(for agent: PersistedAgentSession, shell: String) -> String {
        let escapedShell = shellSingleQuote(shell)
        return "\(agent.resumeCommand); exec \(escapedShell) -l"
    }

    public static func shellSingleQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Extracts an explicit session ID from `claude` CLI arguments (`--resume`, `-r`, `--session-id`).
    public static func extractSessionID(fromArguments arguments: [String]) -> String? {
        var i = 0
        while i < arguments.count {
            let arg = arguments[i]
            if arg == "--resume" || arg == "-r" || arg == "--session-id" {
                if i + 1 < arguments.count {
                    let value = arguments[i + 1]
                    if !value.isEmpty && !value.hasPrefix("-") {
                        return value
                    }
                }
            } else if arg.hasPrefix("--resume=") {
                let value = String(arg.dropFirst("--resume=".count))
                if !value.isEmpty { return value }
            } else if arg.hasPrefix("--session-id=") {
                let value = String(arg.dropFirst("--session-id=".count))
                if !value.isEmpty { return value }
            }
            i += 1
        }
        return nil
    }

    /// Encodes a filesystem path the same way Claude Code names directories under `~/.claude/projects/`.
    /// Any character outside ASCII alphanumerics and `-` is replaced with `-`.
    public static func encodeProjectDirectoryName(for path: String) -> String {
        let normalized = (path as NSString).standardizingPath
        var result = ""
        result.reserveCapacity(normalized.count)
        for scalar in normalized.unicodeScalars {
            let isAsciiAlphaNum =
                (scalar.value >= 48 && scalar.value <= 57) ||  // 0-9
                (scalar.value >= 65 && scalar.value <= 90) ||  // A-Z
                (scalar.value >= 97 && scalar.value <= 122) || // a-z
                scalar.value == 45                             // -
            result.append(isAsciiAlphaNum ? Character(scalar) : "-")
        }
        return result
    }

    public static func readLiveSessionID(pid: pid_t, claudeDir: URL) -> String? {
        guard pid > 0 else { return nil }
        let fileURL = claudeDir
            .appendingPathComponent("sessions", isDirectory: true)
            .appendingPathComponent("\(pid).json")
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode(LiveSessionFile.self, from: data),
              let sessionId = decoded.sessionId,
              !sessionId.isEmpty else {
            return nil
        }
        return sessionId
    }

    public static func findLatestProjectSessionID(
        cwd: String,
        claudeDir: URL,
        excluding: Set<String> = []
    ) -> String? {
        let encodedName = encodeProjectDirectoryName(for: cwd)
        let projectDir = claudeDir
            .appendingPathComponent("projects", isDirectory: true)
            .appendingPathComponent(encodedName, isDirectory: true)

        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: projectDir,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        var candidates: [(id: String, modifiedAt: Date)] = []
        for url in entries where url.pathExtension == "jsonl" {
            let stem = url.deletingPathExtension().lastPathComponent
            guard UUID(uuidString: stem) != nil, !excluding.contains(stem) else { continue }
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey])
            guard values?.isRegularFile == true else { continue }
            let modDate = values?.contentModificationDate ?? .distantPast
            candidates.append((stem, modDate))
        }

        return candidates.max(by: { $0.modifiedAt < $1.modifiedAt })?.id
    }
}

/// Persists and restores Arlanda's workspace state as JSON in Application Support.
public enum WorkspacePersistence {
    public static var defaultFileURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("Arlanda", isDirectory: true)
            .appendingPathComponent("sessions.json")
    }

    public static func save(_ snapshot: WorkspaceSnapshot, to url: URL = defaultFileURL) throws {
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(snapshot)
        try data.write(to: url, options: .atomic)
    }

    public static func load(from url: URL = defaultFileURL) -> WorkspaceSnapshot? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(WorkspaceSnapshot.self, from: data)
    }
}
