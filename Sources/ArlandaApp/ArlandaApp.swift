import SwiftUI
import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var onSaveBeforeExit: (() -> Void)?
    var onTerminate: (() -> Void)?
    var runningAgentsProvider: (() -> [RunningAgentSession])?

    private var isTerminationConfirmed = false
    private var hasSavedForTermination = false
    private var isPresentingExitConfirmation = false
    private var windowCloseProxies: [ObjectIdentifier: WindowCloseProxyDelegate] = [:]

    private func saveOnceForTermination() {
        guard !hasSavedForTermination else { return }
        hasSavedForTermination = true
        onSaveBeforeExit?()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Ensure the app behaves as a regular foreground macOS app even when launched via `swift run`
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if isTerminationConfirmed {
            saveOnceForTermination()
            return .terminateNow
        }
        if confirmExitIfNeeded() {
            saveOnceForTermination()
            return .terminateNow
        }
        return .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        saveOnceForTermination()
        onTerminate?()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    /// Attaches a non-destructive `NSWindowDelegate` proxy to intercept clicking the red close button
    /// before the window closes and triggers app termination.
    func installWindowCloseGuard(on window: NSWindow) {
        let key = ObjectIdentifier(window)
        guard windowCloseProxies[key] == nil,
              !(window.delegate is WindowCloseProxyDelegate) else {
            return
        }

        let proxy = WindowCloseProxyDelegate(originalDelegate: window.delegate) { [weak self] closingWindow in
            guard let self else { return true }
            let otherVisibleMainWindows = NSApp.windows.filter {
                $0 !== closingWindow && $0.isVisible && $0.canBecomeMain
            }
            // Only prompt when closing this window will shut down the app
            guard otherVisibleMainWindows.isEmpty else { return true }
            if self.confirmExitIfNeeded() {
                self.saveOnceForTermination()
                return true
            }
            return false
        } onDidClose: { [weak self] closedWindow in
            self?.windowCloseProxies.removeValue(forKey: ObjectIdentifier(closedWindow))
        }

        windowCloseProxies[key] = proxy
        window.delegate = proxy
    }

    /// Prompts the user if any agents are currently running in any terminal.
    /// Returns `true` if exit should proceed, or `false` if the user cancelled.
    @discardableResult
    func confirmExitIfNeeded() -> Bool {
        if isTerminationConfirmed {
            return true
        }
        guard !isPresentingExitConfirmation else {
            return false
        }

        let runningAgents = runningAgentsProvider?() ?? []
        guard !runningAgents.isEmpty else {
            return true
        }

        isPresentingExitConfirmation = true
        defer { isPresentingExitConfirmation = false }

        NSApp.activate(ignoringOtherApps: true)

        let alert = NSAlert()
        alert.alertStyle = .warning

        let count = runningAgents.count
        if count == 1 {
            alert.messageText = "Quit Arlanda with 1 running agent?"
        } else {
            alert.messageText = "Quit Arlanda with \(count) running agents?"
        }

        let maxListed = 6
        let listedLines = runningAgents.prefix(maxListed).map { "• \($0.displayLabel)" }
        let overflowCount = count - maxListed
        let bulletList = (overflowCount > 0
            ? listedLines + ["• …and \(overflowCount) more"]
            : listedLines
        ).joined(separator: "\n")

        let header = count == 1
            ? "Closing Arlanda will terminate the running agent session in:"
            : "Closing Arlanda will terminate the running agent sessions in:"
        alert.informativeText = "\(header)\n\n\(bulletList)"

        alert.addButton(withTitle: "Cancel")
        let quitButton = alert.addButton(withTitle: "Quit")
        quitButton.hasDestructiveAction = true

        let response = alert.runModal()
        if response == .alertSecondButtonReturn {
            isTerminationConfirmed = true
            return true
        }
        return false
    }
}

/// Forwarding `NSWindowDelegate` proxy that intercepts `windowShouldClose(_:)` while preserving
/// SwiftUI's internal window delegate behavior.
private final class WindowCloseProxyDelegate: NSObject, NSWindowDelegate {
    private weak var originalDelegate: NSWindowDelegate?
    private let shouldCloseHandler: @MainActor (NSWindow) -> Bool
    private let didCloseHandler: @MainActor (NSWindow) -> Void

    init(
        originalDelegate: NSWindowDelegate?,
        shouldClose: @escaping @MainActor (NSWindow) -> Bool,
        onDidClose: @escaping @MainActor (NSWindow) -> Void
    ) {
        self.originalDelegate = originalDelegate
        self.shouldCloseHandler = shouldClose
        self.didCloseHandler = onDidClose
        super.init()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        let allowed = MainActor.assumeIsolated {
            shouldCloseHandler(sender)
        }
        guard allowed else { return false }
        return originalDelegate?.windowShouldClose?(sender) ?? true
    }

    func windowWillClose(_ notification: Notification) {
        originalDelegate?.windowWillClose?(notification)
        if let window = notification.object as? NSWindow {
            MainActor.assumeIsolated {
                didCloseHandler(window)
            }
        }
    }

    override func responds(to aSelector: Selector!) -> Bool {
        if super.responds(to: aSelector) {
            return true
        }
        return originalDelegate?.responds(to: aSelector) ?? false
    }

    override func forwardingTarget(for aSelector: Selector!) -> Any? {
        if let originalDelegate, originalDelegate.responds(to: aSelector) {
            return originalDelegate
        }
        return super.forwardingTarget(for: aSelector)
    }
}

/// Captures the hosting `NSWindow` once attached so `AppDelegate` can install the close guard.
private struct WindowCloseGuardInstaller: NSViewRepresentable {
    let onWindowAttached: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = WindowObserverView()
        view.onWindowAttached = onWindowAttached
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if let observer = nsView as? WindowObserverView {
            observer.onWindowAttached = onWindowAttached
            if let window = observer.window {
                onWindowAttached(window)
            }
        }
    }

    private final class WindowObserverView: NSView {
        var onWindowAttached: ((NSWindow) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window {
                onWindowAttached?(window)
            }
        }
    }
}

@main
struct ArlandaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = TerminalStore()

    var body: some Scene {
        WindowGroup("Arlanda") {
            ContentView(store: store)
                .background(
                    WindowCloseGuardInstaller { window in
                        appDelegate.installWindowCloseGuard(on: window)
                    }
                )
                .onAppear {
                    appDelegate.runningAgentsProvider = { [weak store] in
                        store?.runningAgentSessions() ?? []
                    }
                    appDelegate.onSaveBeforeExit = { [weak store] in
                        store?.saveWorkspaceState()
                    }
                    appDelegate.onTerminate = { [weak store] in
                        store?.stopIPCServer()
                    }
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1360, height: 860)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Terminal") {
                    store.spawnTerminal()
                }
                .keyboardShortcut("n", modifiers: [.command])

                Button("New Terminal with Options…") {
                    store.showSpawnPopover = true
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])

                Divider()

                Button("Close Terminal") {
                    store.closeFocusedTerminal()
                }
                .keyboardShortcut("w", modifiers: [.command])

                Button("Clear Non-Running Terminals") {
                    store.closeNonRunningTerminals()
                }
                .disabled(store.nonRunningSessionCount == 0)
            }

            CommandMenu("View") {
                Button(store.expandedSessionID == nil ? "Expand Terminal Overlay" : "Collapse Terminal Overlay") {
                    store.toggleExpandFocused()
                }
                .keyboardShortcut("d", modifiers: [.command])

                Divider()

                Button("Zoom In Grid") {
                    store.zoomIn()
                }
                .keyboardShortcut("+", modifiers: [.command])

                Button("Zoom Out Grid") {
                    store.zoomOut()
                }
                .keyboardShortcut("-", modifiers: [.command])

                Button("Fit Grid to Frame") {
                    store.fitToFrame()
                }
                .keyboardShortcut("0", modifiers: [.command])
            }

            CommandMenu("Navigate") {
                Button("Focus Left") { store.moveFocus(.left) }
                    .keyboardShortcut(.leftArrow, modifiers: [.command])
                Button("Focus Right") { store.moveFocus(.right) }
                    .keyboardShortcut(.rightArrow, modifiers: [.command])
                Button("Focus Up") { store.moveFocus(.up) }
                    .keyboardShortcut(.upArrow, modifiers: [.command])
                Button("Focus Down") { store.moveFocus(.down) }
                    .keyboardShortcut(.downArrow, modifiers: [.command])

                Divider()

                ForEach(1...9, id: \.self) { number in
                    Button("Focus Terminal \(number)") {
                        store.focusTerminal(atOneBasedIndex: number)
                    }
                    .keyboardShortcut(KeyEquivalent(Character("\(number)")), modifiers: [.command])
                }
            }
        }
    }
}
