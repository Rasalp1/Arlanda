import Foundation
import AppKit
import SwiftTerm
import ArlandaIPC

/// Represents a single live terminal session, owning its SwiftTerm view and tracking
/// heuristic activity status, programmatic overrides, and process lifecycle.
@MainActor
final class TerminalSession: ObservableObject, Identifiable {
    let id: String
    let createdAt: Date

    @Published var title: String
    @Published var hasCustomTitle: Bool
    @Published var cwd: String
    @Published var initialCommand: String?
    @Published var heuristicStatus: TerminalStatus = .idle
    @Published var statusOverride: TerminalStatus? = nil
    @Published var exitCode: Int32? = nil
    @Published var isRunning: Bool = true
    /// Not @Published: written on every output batch, so publishing it would re-render the card each time.
    private var lastOutputAt = Date()

    var effectiveStatus: TerminalStatus {
        statusOverride ?? heuristicStatus
    }

    let terminalView: ArlandaTerminalNSView
    /// Tracks whether this session's terminalView is currently owned by the expanded overlay
    /// so outgoing SwiftUI transitions can never steal the view back.
    var isHostedInOverlay: Bool = false
    private var delegateProxy: TerminalDelegateProxy?
    private var idleTimer: Timer?
    private var outputBurstCount: Int = 0
    private var hasReceivedSubstantialOutput = false
    private(set) var hasReceivedUserInput = false
    var isStartupPlaceholder: Bool = false
    private let startTime = Date()

    /// True when this session is the untouched default shell created at app startup.
    var isTrulyEmptyStartupSession: Bool {
        isStartupPlaceholder
            && isRunning
            && initialCommand == nil
            && !hasReceivedUserInput
            && !hasCustomTitle
            && statusOverride == nil
    }

    var onRequestClose: ((String) -> Void)?
    var onFocusRequested: ((String) -> Void)?
    var isFocusedProvider: (() -> Bool)?
    var onStateChanged: (() -> Void)?
    var onRunningStateChanged: (() -> Void)?

    init(
        id: String = String(UUID().uuidString.prefix(8)).lowercased(),
        title: String? = nil,
        hasCustomTitle: Bool? = nil,
        cwd: String = FileManager.default.homeDirectoryForCurrentUser.path,
        command: String? = nil,
        resumableAgent: PersistedAgentSession? = nil
    ) {
        self.id = id
        self.createdAt = Date()
        let normalizedCwd = (cwd as NSString).expandingTildeInPath
        let resolvedCommand = command?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true ? nil : command
        self.cwd = normalizedCwd
        self.initialCommand = resolvedCommand

        if let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            self.title = title
            self.hasCustomTitle = hasCustomTitle ?? true
        } else if let cmd = resolvedCommand {
            self.title = String(cmd.prefix(32))
            self.hasCustomTitle = hasCustomTitle ?? false
        } else {
            self.title = Self.shortFolderName(for: normalizedCwd)
            self.hasCustomTitle = hasCustomTitle ?? false
        }

        self.terminalView = ArlandaTerminalNSView(frame: NSRect(x: 0, y: 0, width: 640, height: 420))
        let proxy = TerminalDelegateProxy(session: self)
        self.delegateProxy = proxy
        self.terminalView.processDelegate = proxy

        self.terminalView.onOutputActivity = { [weak self] hasBell in
            Task { @MainActor in
                self?.handleOutputActivity(hasBell: hasBell)
            }
        }
        self.terminalView.onUserInput = { [weak self] in
            Task { @MainActor in
                self?.handleUserInput()
            }
        }
        self.terminalView.onMouseDownFocus = { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.onFocusRequested?(self.id)
            }
        }

        startProcess(resumableAgent: resumableAgent)
    }

    deinit {
        idleTimer?.invalidate()
    }

    func startProcess(resumableAgent: PersistedAgentSession? = nil) {
        cancelIdleTimer()
        exitCode = nil
        let wasRunning = isRunning
        isRunning = true
        if !wasRunning {
            onRunningStateChanged?()
        }

        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        let shellName = (shell as NSString).lastPathComponent
        let resumeShellCmd = resumableAgent.map {
            ClaudeSessionResolver.buildResumeShellCommand(for: $0, shell: shell)
        }

        let hasStartupWork = (resumeShellCmd != nil) || (initialCommand != nil)
        heuristicStatus = hasStartupWork ? .active : .idle
        hasReceivedSubstantialOutput = hasStartupWork
        outputBurstCount = 0

        let workingDir = FileManager.default.fileExists(atPath: cwd)
            ? cwd
            : FileManager.default.homeDirectoryForCurrentUser.path

        var envDict = ProcessInfo.processInfo.environment
        envDict["TERM"] = "xterm-256color"
        envDict["COLORTERM"] = "truecolor"
        envDict["ARLANDA_TERMINAL_ID"] = id
        envDict["ARLANDA_SOCKET"] = IPCSocketConfig.socketPath
        envDict["PWD"] = workingDir
        if envDict["LANG"] == nil {
            envDict["LANG"] = "en_US.UTF-8"
        }
        let env = envDict.map { "\($0.key)=\($0.value)" }

        if let resumeCmd = resumeShellCmd {
            terminalView.feed(text: "\u{1B}[90m--- Resuming Claude session ---\u{1B}[0m\r\n")
            terminalView.startProcess(
                executable: shell,
                args: ["-l", "-i", "-c", resumeCmd],
                environment: env,
                execName: shellName,
                currentDirectory: workingDir
            )
        } else if let cmd = initialCommand {
            terminalView.startProcess(
                executable: shell,
                args: ["-l", "-i", "-c", cmd],
                environment: env,
                execName: shellName,
                currentDirectory: workingDir
            )
        } else {
            terminalView.startProcess(
                executable: shell,
                args: ["-l"],
                environment: env,
                execName: "-\(shellName)",
                currentDirectory: workingDir
            )
        }
    }

    func restart() {
        statusOverride = nil
        terminalView.feed(text: "\r\n\u{1B}[90m--- Restarting session ---\u{1B}[0m\r\n")
        startProcess()
    }

    func focusTerminal() {
        terminalView.window?.makeFirstResponder(terminalView)
        if heuristicStatus == .waiting {
            heuristicStatus = .idle
        }
    }

    func terminate() {
        cancelIdleTimer()
        terminalView.terminate()
    }

    /// Detects whether an agent is currently running in this terminal session.
    /// Returns the detected agent name (e.g. "Claude", "Codex") if identified, or `""` if
    /// the session is running an explicit startup command or agent-reported active/waiting status.
    /// Returns `nil` when no agent is running.
    func runningAgentDescription() -> String? {
        guard isRunning else { return nil }

        if let pid = terminalView.process?.shellPid, pid > 0,
           let detected = AgentProcessDetector.detectRunningAgent(rootPid: pid) {
            return detected.name
        }

        if statusOverride == .active || statusOverride == .waiting {
            return ""
        }

        if let cmd = initialCommand, !cmd.isEmpty {
            return ""
        }

        return nil
    }

    /// Captures the live state of this terminal (including live `cwd` and resumable Claude session ID)
    /// so it can be restored when Arlanda reopens.
    func snapshotForPersistence(excludingClaudeSessionIDs: Set<String> = []) -> PersistedTerminalSession {
        let shellPid = terminalView.process?.shellPid ?? 0
        let detectedAgent: DetectedAgent? = (isRunning && shellPid > 0)
            ? AgentProcessDetector.detectRunningAgent(rootPid: shellPid)
            : nil

        let liveCwd: String = {
            if let agentCwd = detectedAgent?.cwd, FileManager.default.fileExists(atPath: agentCwd) {
                return agentCwd
            }
            if shellPid > 0,
               let shellCwd = AgentProcessDetector.processWorkingDirectory(for: shellPid),
               FileManager.default.fileExists(atPath: shellCwd) {
                return shellCwd
            }
            return cwd
        }()

        var resumableAgent: PersistedAgentSession? = nil
        if let detectedAgent, detectedAgent.name == "Claude" {
            resumableAgent = ClaudeSessionResolver.resolve(
                agent: detectedAgent,
                fallbackCwd: liveCwd,
                excludingSessionIDs: excludingClaudeSessionIDs
            )
        }

        return PersistedTerminalSession(
            id: id,
            title: title,
            hasCustomTitle: hasCustomTitle,
            cwd: liveCwd,
            initialCommand: initialCommand,
            resumableAgent: resumableAgent
        )
    }

    // MARK: - Activity Heuristics

    private func handleOutputActivity(hasBell: Bool) {
        guard isRunning else { return }
        lastOutputAt = Date()

        // Ignore the initial ~1.0s shell prompt boot noise for plain shells
        let elapsedSinceStart = lastOutputAt.timeIntervalSince(startTime)
        if initialCommand == nil && elapsedSinceStart < 1.0 && !hasBell {
            return
        }

        if hasBell {
            cancelIdleTimer()
            if heuristicStatus != .waiting { heuristicStatus = .waiting }
            return
        }

        outputBurstCount += 1
        if outputBurstCount >= 2 || initialCommand != nil {
            hasReceivedSubstantialOutput = true
        }

        // Only assign on change: every @Published write re-renders the card.
        if heuristicStatus != .active { heuristicStatus = .active }

        // One timer per quiet period, not one per output batch.
        if idleTimer == nil { scheduleIdleCheck(after: Self.quietInterval) }
    }

    private static let quietInterval: TimeInterval = 2.5

    private func scheduleIdleCheck(after delay: TimeInterval) {
        idleTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            // Scheduled on the main run loop, so this is already the main actor.
            MainActor.assumeIsolated { self?.idleCheck() }
        }
    }

    private func cancelIdleTimer() {
        idleTimer?.invalidate()
        idleTimer = nil
    }

    private func idleCheck() {
        idleTimer = nil
        let remaining = Self.quietInterval - Date().timeIntervalSince(lastOutputAt)
        if remaining > 0.05 {
            scheduleIdleCheck(after: remaining)
        } else {
            handleOutputQuiet()
        }
    }

    private func handleOutputQuiet() {
        guard isRunning else { return }
        let isFocused = isFocusedProvider?() ?? false
        if hasReceivedSubstantialOutput && !isFocused {
            heuristicStatus = .waiting
        } else {
            heuristicStatus = .idle
        }
        outputBurstCount = 0
    }

    private func handleUserInput() {
        guard isRunning else { return }
        hasReceivedUserInput = true
        if heuristicStatus == .waiting {
            heuristicStatus = .idle
        }
    }

    fileprivate func handleTitleChange(_ newTitle: String) {
        guard !hasCustomTitle else { return }
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            title = trimmed
        }
    }

    fileprivate func handleDirectoryChange(_ directory: String?) {
        guard let directory, !directory.isEmpty else { return }
        if let url = URL(string: directory), url.isFileURL {
            cwd = url.path
        } else {
            cwd = directory
        }
        if !hasCustomTitle && initialCommand == nil {
            title = Self.shortFolderName(for: cwd)
        }
        onStateChanged?()
    }

    fileprivate func handleProcessTerminated(exitCode: Int32?) {
        cancelIdleTimer()
        let code = exitCode ?? 0
        self.exitCode = code
        self.isRunning = false

        // Plain interactive shell exiting cleanly closes the card immediately
        if initialCommand == nil && code == 0 {
            onRequestClose?(id)
            return
        }

        heuristicStatus = (code == 0) ? .done : .error
        onRunningStateChanged?()
    }

    var displayPath: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if cwd == home { return "~" }
        if cwd.hasPrefix(home + "/") {
            return "~" + cwd.dropFirst(home.count)
        }
        return cwd
    }

    static func shortFolderName(for path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if path == home { return "~" }
        let name = (path as NSString).lastPathComponent
        return name.isEmpty ? "/" : name
    }
}

/// Bridges LocalProcessTerminalViewDelegate callbacks safely to @MainActor TerminalSession.
private final class TerminalDelegateProxy: LocalProcessTerminalViewDelegate {
    weak var session: TerminalSession?

    init(session: TerminalSession) {
        self.session = session
    }

    func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}

    func setTerminalTitle(source: LocalProcessTerminalView, title: String) {
        Task { @MainActor [weak session] in
            session?.handleTitleChange(title)
        }
    }

    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {
        Task { @MainActor [weak session] in
            session?.handleDirectoryChange(directory)
        }
    }

    func processTerminated(source: TerminalView, exitCode: Int32?) {
        Task { @MainActor [weak session] in
            session?.handleProcessTerminated(exitCode: exitCode)
        }
    }
}
