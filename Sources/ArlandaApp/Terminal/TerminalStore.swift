import Foundation
import SwiftUI
import ArlandaIPC

enum FocusDirection {
    case left, right, up, down
}

/// Summary of a terminal session currently running an agent, used for exit confirmation.
struct RunningAgentSession {
    let sessionID: String
    let terminalTitle: String
    let agentName: String?

    var displayLabel: String {
        if let agentName, !agentName.isEmpty,
           !terminalTitle.localizedCaseInsensitiveContains(agentName) {
            return "\(terminalTitle) (\(agentName))"
        }
        return terminalTitle
    }
}

/// Preconfigured terminal launch targets shown in the New Terminal dropdown.
struct TerminalPreset: Identifiable, Hashable, Decodable {
    let id: String
    let name: String
    let icon: String
    /// Target directory to start the shell in; `nil` opens a blank terminal in `~`.
    let path: String?

    /// User-defined presets from `~/Library/Application Support/Arlanda/presets.json`, read once at launch.
    static let repositories: [TerminalPreset] = {
        let url = WorkspacePersistence.defaultFileURL
            .deletingLastPathComponent()
            .appendingPathComponent("presets.json")
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        do {
            return try JSONDecoder().decode([TerminalPreset].self, from: Data(contentsOf: url))
        } catch {
            NSLog("Arlanda: ignoring invalid presets.json: %@", String(describing: error))
            return []
        }
    }()

    static let blank = TerminalPreset(
        id: "blank",
        name: "Blank Terminal",
        icon: "terminal",
        path: nil
    )

    static let all: [TerminalPreset] = repositories + [blank]
}

/// Central store for all active terminals, focus state, expanded overlay, canvas zoom, and IPC commands.
@MainActor
final class TerminalStore: ObservableObject {
    @Published var sessions: [TerminalSession] = []
    @Published var focusedSessionID: String? = nil
    @Published var expandedSessionID: String? = nil {
        didSet {
            for session in sessions {
                session.isHostedInOverlay = (session.id == expandedSessionID)
            }
        }
    }
    @Published var showSpawnPopover: Bool = false

    /// Canvas zoom factor (1.0 = Fit to Frame)
    @Published var zoomScale: CGFloat = 1.0

    private var ipcServer: IPCSocketServer?
    private let workspaceFileURL: URL
    private var pendingSaveWorkItem: DispatchWorkItem?

    init(workspaceFileURL: URL = WorkspacePersistence.defaultFileURL) {
        self.workspaceFileURL = workspaceFileURL
        startIPCServer()
        if !restoreWorkspaceState() {
            // Launch with 1 fresh terminal ready to go
            let initial = spawnTerminal()
            initial.isStartupPlaceholder = true
        }
    }

    // MARK: - Workspace Persistence

    @discardableResult
    private func restoreWorkspaceState() -> Bool {
        guard let saved = WorkspacePersistence.load(from: workspaceFileURL), !saved.sessions.isEmpty else {
            return false
        }

        zoomScale = CGFloat(min(2.5, max(0.5, saved.zoomScale)))

        var restored: [TerminalSession] = []
        restored.reserveCapacity(saved.sessions.count)
        for item in saved.sessions {
            let session = TerminalSession(
                id: item.id,
                title: item.title,
                hasCustomTitle: item.hasCustomTitle,
                cwd: item.cwd,
                command: item.initialCommand,
                resumableAgent: item.resumableAgent
            )
            attachCallbacks(to: session)
            restored.append(session)
        }

        sessions = restored
        if let savedFocus = saved.focusedSessionID,
           sessions.contains(where: { $0.id == savedFocus }) {
            focusTerminal(id: savedFocus)
        } else if let first = sessions.first {
            focusTerminal(id: first.id)
        }
        return true
    }

    /// Captures all live sessions (including live working directories and active Claude session IDs)
    /// and writes them atomically to disk so they can be restored on next launch.
    func saveWorkspaceState() {
        pendingSaveWorkItem?.cancel()
        pendingSaveWorkItem = nil

        let snapshots: [PersistedTerminalSession]
        if sessions.count == 1 && sessions[0].isTrulyEmptyStartupSession {
            snapshots = []
        } else {
            var claimedClaudeIDs: Set<String> = []
            snapshots = sessions.map { session in
                let snap = session.snapshotForPersistence(excludingClaudeSessionIDs: claimedClaudeIDs)
                if let claudeID = snap.resumableAgent?.sessionId {
                    claimedClaudeIDs.insert(claudeID)
                }
                return snap
            }
        }

        let state = WorkspaceSnapshot(
            focusedSessionID: focusedSessionID,
            zoomScale: Double(zoomScale),
            sessions: snapshots
        )
        try? WorkspacePersistence.save(state, to: workspaceFileURL)
    }

    func scheduleWorkspaceSave() {
        pendingSaveWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                self?.saveWorkspaceState()
            }
        }
        pendingSaveWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    private func attachCallbacks(to session: TerminalSession) {
        session.onRequestClose = { [weak self] id in
            self?.closeTerminal(id: id)
        }
        session.onFocusRequested = { [weak self] id in
            self?.focusTerminal(id: id)
        }
        session.isFocusedProvider = { [weak self, weak session] in
            guard let self, let session else { return false }
            return self.focusedSessionID == session.id
        }
        session.onStateChanged = { [weak self] in
            self?.scheduleWorkspaceSave()
        }
        session.onRunningStateChanged = { [weak self] in
            self?.objectWillChange.send()
        }
    }

    func startIPCServer() {
        let server = IPCSocketServer { [weak self] request in
            guard let self else {
                return IPCResponse(ok: false, error: "Store unavailable")
            }
            return await self.handleIPC(request)
        }
        server.start()
        self.ipcServer = server
    }

    func stopIPCServer() {
        ipcServer?.stop()
        ipcServer = nil
    }

    // MARK: - Terminal CRUD

    @discardableResult
    func spawnTerminal(
        title: String? = nil,
        cwd: String? = nil,
        command: String? = nil,
        reuseEmptyStartupSession: Bool = false
    ) -> TerminalSession {
        let resolvedCwd = cwd ?? focusedSession?.cwd ?? FileManager.default.homeDirectoryForCurrentUser.path
        let session = TerminalSession(title: title, cwd: resolvedCwd, command: command)
        attachCallbacks(to: session)

        if reuseEmptyStartupSession,
           sessions.count == 1,
           sessions[0].isTrulyEmptyStartupSession {
            let old = sessions[0]
            let wasExpanded = (expandedSessionID == old.id)
            sessions[0] = session
            old.terminate()
            if wasExpanded {
                expandedSessionID = session.id
            }
        } else {
            sessions.append(session)
        }

        focusTerminal(id: session.id)
        scheduleWorkspaceSave()
        return session
    }

    @discardableResult
    func spawnPreset(_ preset: TerminalPreset) -> TerminalSession {
        if let path = preset.path {
            return spawnTerminal(title: preset.name, cwd: path)
        } else {
            return spawnTerminal(cwd: FileManager.default.homeDirectoryForCurrentUser.path)
        }
    }

    static let pullRepoCommand = "git checkout main && git pull"

    @discardableResult
    func pullAllRepos(presets: [TerminalPreset] = TerminalPreset.repositories) -> [TerminalSession] {
        var spawned: [TerminalSession] = []
        for preset in presets {
            guard let path = preset.path else { continue }
            let session = spawnTerminal(
                title: preset.name,
                cwd: path,
                command: Self.pullRepoCommand,
                reuseEmptyStartupSession: true
            )
            spawned.append(session)
        }
        return spawned
    }

    var nonRunningSessionCount: Int {
        sessions.filter { !$0.isRunning }.count
    }

    func closeNonRunningTerminals() {
        let stopped = sessions.filter { !$0.isRunning }
        guard !stopped.isEmpty else { return }

        let stoppedIDs = Set(stopped.map(\.id))
        for session in stopped {
            session.terminate()
        }
        sessions.removeAll { stoppedIDs.contains($0.id) }

        if let expandedID = expandedSessionID, stoppedIDs.contains(expandedID) {
            expandedSessionID = nil
        }

        if let focusedID = focusedSessionID, stoppedIDs.contains(focusedID) {
            if let first = sessions.first {
                focusTerminal(id: first.id)
            } else {
                focusedSessionID = nil
            }
        }
        scheduleWorkspaceSave()
    }

    func closeTerminal(id: String) {
        guard let idx = sessions.firstIndex(where: { $0.id == id }) else { return }
        let removed = sessions.remove(at: idx)
        removed.terminate()

        if expandedSessionID == id {
            expandedSessionID = nil
        }

        if focusedSessionID == id {
            if sessions.isEmpty {
                focusedSessionID = nil
            } else {
                let nextIdx = min(idx, sessions.count - 1)
                focusTerminal(id: sessions[nextIdx].id)
            }
        }
        scheduleWorkspaceSave()
    }

    func closeFocusedTerminal() {
        guard let id = focusedSessionID else { return }
        closeTerminal(id: id)
    }

    /// Returns all terminal sessions that currently have a running agent.
    func runningAgentSessions() -> [RunningAgentSession] {
        sessions.compactMap { session in
            guard let agentDesc = session.runningAgentDescription() else { return nil }
            return RunningAgentSession(
                sessionID: session.id,
                terminalTitle: session.title,
                agentName: agentDesc.isEmpty ? nil : agentDesc
            )
        }
    }

    // MARK: - Focus, Expand & Reorder

    var focusedSession: TerminalSession? {
        sessions.first { $0.id == focusedSessionID }
    }

    var expandedSession: TerminalSession? {
        sessions.first { $0.id == expandedSessionID }
    }

    func focusTerminal(id: String) {
        guard let session = sessions.first(where: { $0.id == id }) else { return }
        focusedSessionID = id
        DispatchQueue.main.async {
            session.focusTerminal()
        }
    }

    func focusTerminal(atOneBasedIndex index: Int) {
        let zeroIdx = index - 1
        guard zeroIdx >= 0 && zeroIdx < sessions.count else { return }
        focusTerminal(id: sessions[zeroIdx].id)
    }

    func toggleExpandFocused() {
        if expandedSessionID != nil {
            expandedSessionID = nil
            if let focused = focusedSession {
                DispatchQueue.main.async { focused.focusTerminal() }
            }
        } else if let id = focusedSessionID ?? sessions.first?.id {
            focusedSessionID = id
            expandedSessionID = id
            if let session = sessions.first(where: { $0.id == id }) {
                DispatchQueue.main.async { session.focusTerminal() }
            }
        }
    }

    func toggleExpand(id: String) {
        if expandedSessionID == id {
            expandedSessionID = nil
        } else {
            focusedSessionID = id
            expandedSessionID = id
        }
        if let session = sessions.first(where: { $0.id == id }) {
            DispatchQueue.main.async { session.focusTerminal() }
        }
    }

    func moveSession(fromID sourceID: String, toID targetID: String) {
        guard sourceID != targetID,
              let fromIndex = sessions.firstIndex(where: { $0.id == sourceID }),
              let toIndex = sessions.firstIndex(where: { $0.id == targetID })
        else { return }

        withAnimation(.snappy(duration: 0.2)) {
            let item = sessions.remove(at: fromIndex)
            sessions.insert(item, at: toIndex)
        }
        scheduleWorkspaceSave()
    }

    func moveFocus(_ direction: FocusDirection) {
        guard !sessions.isEmpty else { return }
        guard let currentID = focusedSessionID,
              let currentIdx = sessions.firstIndex(where: { $0.id == currentID }) else {
            focusTerminal(id: sessions[0].id)
            return
        }

        let rows = GridLayoutCalculator.rowDistribution(count: sessions.count)
        // Find (row, col) of currentIdx
        var rowIdx = 0
        var colIdx = 0
        var offset = 0
        for (r, count) in rows.enumerated() {
            if currentIdx < offset + count {
                rowIdx = r
                colIdx = currentIdx - offset
                break
            }
            offset += count
        }

        var targetRow = rowIdx
        var targetCol = colIdx

        switch direction {
        case .left:
            if colIdx > 0 {
                targetCol -= 1
            } else if rowIdx > 0 {
                targetRow -= 1
                targetCol = rows[targetRow] - 1
            }
        case .right:
            if colIdx + 1 < rows[rowIdx] {
                targetCol += 1
            } else if rowIdx + 1 < rows.count {
                targetRow += 1
                targetCol = 0
            }
        case .up:
            if rowIdx > 0 {
                targetRow -= 1
                targetCol = min(colIdx, rows[targetRow] - 1)
            }
        case .down:
            if rowIdx + 1 < rows.count {
                targetRow += 1
                targetCol = min(colIdx, rows[targetRow] - 1)
            }
        }

        let targetOffset = rows.prefix(targetRow).reduce(0, +)
        let targetIdx = targetOffset + targetCol
        if targetIdx >= 0 && targetIdx < sessions.count {
            focusTerminal(id: sessions[targetIdx].id)
        }
    }

    // MARK: - Zoom Controls

    func zoomIn() {
        withAnimation(.easeOut(duration: 0.15)) {
            zoomScale = min(2.5, zoomScale + 0.2)
        }
    }

    func zoomOut() {
        withAnimation(.easeOut(duration: 0.15)) {
            zoomScale = max(0.5, zoomScale - 0.2)
        }
    }

    func fitToFrame() {
        withAnimation(.snappy(duration: 0.2)) {
            zoomScale = 1.0
        }
    }

    // MARK: - IPC Handling

    private func handleIPC(_ request: IPCRequest) -> IPCResponse {
        switch request.command {
        case .spawn:
            let session = spawnTerminal(
                title: request.title,
                cwd: request.cwd,
                command: request.cmd,
                reuseEmptyStartupSession: true
            )
            NSApp.activate(ignoringOtherApps: false)
            return IPCResponse(ok: true, id: session.id)

        case .status:
            guard let id = request.id, let session = sessions.first(where: { $0.id == id }) else {
                return IPCResponse(ok: false, error: "Terminal not found: \(request.id ?? "")")
            }
            if request.clearOverride == true {
                session.statusOverride = nil
            } else if let status = request.status {
                session.statusOverride = status
            } else {
                return IPCResponse(ok: false, error: "Missing status value")
            }
            return IPCResponse(ok: true, id: session.id)

        case .rename:
            guard let id = request.id, let session = sessions.first(where: { $0.id == id }) else {
                return IPCResponse(ok: false, error: "Terminal not found: \(request.id ?? "")")
            }
            if let newTitle = request.title, !newTitle.isEmpty {
                session.title = newTitle
                session.hasCustomTitle = true
                scheduleWorkspaceSave()
            }
            return IPCResponse(ok: true, id: session.id)

        case .focus:
            guard let id = request.id, sessions.contains(where: { $0.id == id }) else {
                return IPCResponse(ok: false, error: "Terminal not found: \(request.id ?? "")")
            }
            focusTerminal(id: id)
            NSApp.activate(ignoringOtherApps: true)
            return IPCResponse(ok: true, id: id)

        case .close:
            guard let id = request.id, sessions.contains(where: { $0.id == id }) else {
                return IPCResponse(ok: false, error: "Terminal not found: \(request.id ?? "")")
            }
            closeTerminal(id: id)
            return IPCResponse(ok: true, id: id)

        case .list:
            let items = sessions.enumerated().map { idx, s in
                TerminalInfo(
                    id: s.id,
                    index: idx + 1,
                    title: s.title,
                    cwd: s.cwd,
                    command: s.initialCommand,
                    status: s.effectiveStatus,
                    exitCode: s.exitCode,
                    isFocused: s.id == focusedSessionID
                )
            }
            return IPCResponse(ok: true, terminals: items)
        }
    }
}
