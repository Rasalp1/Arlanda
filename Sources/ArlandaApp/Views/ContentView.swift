import SwiftUI
import AppKit
import ArlandaIPC

/// Main application window: minimalist shadcn top bar, zoomable dynamic terminal grid,
/// empty state, and temporary Cmd+D full-window terminal overlay.
struct ContentView: View {
    @ObservedObject var store: TerminalStore
    @State private var preZoomWindowFrame: NSRect?
    @State private var hoveredHeaderControls: Set<String> = []

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                topBar
                ShadcnSeparator()

                if store.sessions.isEmpty {
                    emptyState
                } else {
                    TerminalGridView(store: store)
                }
            }

            if let expanded = store.expandedSession {
                expandedOverlay(for: expanded)
            }
        }
        .background(ShadcnTheme.canvas)
        .frame(minWidth: 720, minHeight: 460)
    }

    // MARK: - Top Bar

    private var topBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "square.grid.2x2")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(ShadcnTheme.foreground)

                Text("Arlanda")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(ShadcnTheme.foreground)

                ShadcnBadge(
                    text: "\(store.sessions.count)",
                    variant: .neutral
                )

                if waitingCount > 0 {
                    Button(action: focusNextWaiting) {
                        ShadcnBadge(
                            text: "\(waitingCount) waiting",
                            variant: .warning
                        )
                    }
                    .buttonStyle(.plain)
                    .help("Jump to next terminal waiting for input")
                    .onHover { setHeaderControlHover("waiting", hovering: $0) }
                }
            }

            Spacer()

            // Canvas Zoom & Fit Controls
            HStack(spacing: 4) {
                ShadcnButton(variant: .ghost, size: .icon) {
                    store.zoomOut()
                } label: {
                    Image(systemName: "minus.magnifyingglass")
                        .font(.system(size: 12))
                }
                .help("Zoom out grid (⌘-)")

                Text("\(Int(round(store.zoomScale * 100)))%")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(ShadcnTheme.mutedForeground)
                    .frame(minWidth: 38)

                ShadcnButton(variant: .ghost, size: .icon) {
                    store.zoomIn()
                } label: {
                    Image(systemName: "plus.magnifyingglass")
                        .font(.system(size: 12))
                }
                .help("Zoom in grid (⌘+)")

                ShadcnButton(
                    variant: abs(store.zoomScale - 1.0) > 0.01 ? .outline : .ghost,
                    size: .sm
                ) {
                    store.fitToFrame()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "viewfinder")
                            .font(.system(size: 11.5))
                        Text("Fit")
                    }
                }
                .help("Fit grid to frame (⌘0)")
            }
            .onHover { setHeaderControlHover("zoom", hovering: $0) }

            ShadcnSeparator(vertical: true)
                .frame(height: 16)

            // Clear Non-Running Terminals
            ShadcnButton(
                variant: nonRunningCount > 0 ? .outline : .ghost,
                size: .sm
            ) {
                store.closeNonRunningTerminals()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "xmark.circle")
                        .font(.system(size: 11.5))
                    Text(nonRunningCount > 0 ? "Clear (\(nonRunningCount))" : "Clear")
                }
            }
            .disabled(nonRunningCount == 0)
            .opacity(nonRunningCount == 0 ? 0.45 : 1.0)
            .help("Close all non-running terminals")
            .onHover { setHeaderControlHover("clear", hovering: $0) }

            // Spawn Controls
            HStack(spacing: 4) {
                ShadcnMenuButton(variant: .primary, size: .sm) {
                    newTerminalMenuItems
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .semibold))
                        Text("Terminal")
                    }
                }
                .help("New terminal")

                ShadcnButton(variant: .outline, size: .icon) {
                    store.showSpawnPopover.toggle()
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10.5, weight: .semibold))
                }
                .help("Spawn with options (⌘⇧N)")
                .popover(isPresented: $store.showSpawnPopover, arrowEdge: .bottom) {
                    SpawnPopoverView(store: store)
                }
            }
            .onHover { setHeaderControlHover("spawn", hovering: $0) }
        }
        .padding(.leading, 78)
        .padding(.trailing, 12)
        .frame(height: 40)
        .background(
            ZStack {
                ShadcnTheme.background
                WindowHeaderDoubleClickMonitor(
                    canTrigger: {
                        store.expandedSessionID == nil && hoveredHeaderControls.isEmpty
                    },
                    onDoubleClick: { window in
                        toggleWindowFillScreen(for: window)
                    }
                )
            }
        )
    }

    // MARK: - Expanded Overlay (Cmd+D)

    private func expandedOverlay(for session: TerminalSession) -> some View {
        let index = (store.sessions.firstIndex(where: { $0.id == session.id }) ?? 0) + 1
        return ZStack {
            Color.black.opacity(0.45)
                .ignoresSafeArea()
                .onTapGesture {
                    store.toggleExpandFocused()
                }

            TerminalCardView(
                session: session,
                index: index,
                isFocused: true,
                isExpandedOverlay: true,
                isHostedInOverlayElsewhere: false,
                onFocus: { store.focusTerminal(id: session.id) },
                onToggleExpand: { store.toggleExpand(id: session.id) },
                onClose: { store.closeTerminal(id: session.id) }
            )
            .padding(14)
        }
    }

    // MARK: - Empty State

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "terminal")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(ShadcnTheme.mutedForeground)

            VStack(spacing: 4) {
                Text("No active terminals")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(ShadcnTheme.foreground)
                Text("Press ⌘N or run `arlanda spawn` to launch a terminal.")
                    .font(.system(size: 12))
                    .foregroundStyle(ShadcnTheme.mutedForeground)
            }

            ShadcnMenuButton(variant: .primary, size: .md) {
                newTerminalMenuItems
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus")
                    Text("New Terminal")
                }
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(ShadcnTheme.canvas)
    }

    @ViewBuilder
    private var newTerminalMenuItems: some View {
        ForEach(TerminalPreset.repositories) { preset in
            Button {
                store.spawnPreset(preset)
            } label: {
                Label(preset.name, systemImage: preset.icon)
            }
        }

        if !TerminalPreset.repositories.isEmpty {
            Divider()

            Button {
                store.pullAllRepos()
            } label: {
                Label("Pull all repos", systemImage: "arrow.down.circle")
            }

            Divider()
        }

        Button {
            store.spawnPreset(.blank)
        } label: {
            Label(TerminalPreset.blank.name, systemImage: TerminalPreset.blank.icon)
        }
    }

    // MARK: - Helpers

    private var waitingCount: Int {
        store.sessions.filter { $0.effectiveStatus == .waiting }.count
    }

    private var nonRunningCount: Int {
        store.nonRunningSessionCount
    }

    private func focusNextWaiting() {
        let waiting = store.sessions.filter { $0.effectiveStatus == .waiting }
        guard !waiting.isEmpty else { return }
        if let currentID = store.focusedSessionID,
           let idx = waiting.firstIndex(where: { $0.id == currentID }) {
            let next = waiting[(idx + 1) % waiting.count]
            store.focusTerminal(id: next.id)
        } else {
            store.focusTerminal(id: waiting[0].id)
        }
    }

    private func setHeaderControlHover(_ id: String, hovering: Bool) {
        if hovering {
            hoveredHeaderControls.insert(id)
        } else {
            hoveredHeaderControls.remove(id)
        }
    }

    private func toggleWindowFillScreen(for window: NSWindow) {
        guard !window.styleMask.contains(.fullScreen),
              let screen = window.screen ?? NSScreen.main else {
            return
        }

        let visibleFrame = screen.visibleFrame
        let currentFrame = window.frame
        let tolerance: CGFloat = 4

        let isFillingScreen =
            abs(currentFrame.minX - visibleFrame.minX) <= tolerance &&
            abs(currentFrame.minY - visibleFrame.minY) <= tolerance &&
            abs(currentFrame.width - visibleFrame.width) <= tolerance &&
            abs(currentFrame.height - visibleFrame.height) <= tolerance

        if isFillingScreen {
            let targetFrame: NSRect
            if let saved = preZoomWindowFrame {
                targetFrame = saved
            } else {
                let width = min(1360, visibleFrame.width * 0.85)
                let height = min(860, visibleFrame.height * 0.85)
                let originX = visibleFrame.minX + (visibleFrame.width - width) / 2
                let originY = visibleFrame.minY + (visibleFrame.height - height) / 2
                targetFrame = NSRect(x: originX, y: originY, width: width, height: height)
            }
            preZoomWindowFrame = nil
            window.setFrame(targetFrame, display: true, animate: true)
        } else {
            preZoomWindowFrame = currentFrame
            window.setFrame(visibleFrame, display: true, animate: true)
        }
    }
}

/// Installs an AppKit local mouse monitor scoped to the top bar's exact bounds so double-clicking
/// anywhere in the custom hidden-titlebar header reliably fits/restores the window even when
/// macOS's native titlebar view intercepts events above SwiftUI.
private struct WindowHeaderDoubleClickMonitor: NSViewRepresentable {
    let canTrigger: () -> Bool
    let onDoubleClick: (NSWindow) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(canTrigger: canTrigger, onDoubleClick: onDoubleClick)
    }

    func makeNSView(context: Context) -> NSView {
        let view = PassthroughView()
        context.coordinator.attach(to: view)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.canTrigger = canTrigger
        context.coordinator.onDoubleClick = onDoubleClick
        context.coordinator.attach(to: nsView)
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.detach()
    }

    final class Coordinator {
        var canTrigger: () -> Bool
        var onDoubleClick: (NSWindow) -> Void
        private weak var hostView: NSView?
        private var monitor: Any?

        init(canTrigger: @escaping () -> Bool, onDoubleClick: @escaping (NSWindow) -> Void) {
            self.canTrigger = canTrigger
            self.onDoubleClick = onDoubleClick
        }

        func attach(to view: NSView) {
            hostView = view
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
                guard let self,
                      event.clickCount == 2,
                      let view = self.hostView,
                      let window = view.window,
                      event.window === window else {
                    return event
                }

                let location = event.locationInWindow
                let trafficLightsMaxX: CGFloat = {
                    if let zoomButton = window.standardWindowButton(.zoomButton) {
                        return zoomButton.convert(zoomButton.bounds, to: nil).maxX + 6
                    }
                    return 78
                }()

                // 1. Native macOS titlebar strip horizontally next to the red/yellow/green buttons
                let titlebarBottom = min(window.contentLayoutRect.maxY, window.frame.height - 28)
                let inNativeTitlebar = location.y >= titlebarBottom
                    && location.y <= window.frame.height
                    && location.x >= trafficLightsMaxX
                    && self.canTrigger()

                // 2. Empty areas of the app's custom top bar right below it
                let localPoint = view.convert(location, from: nil)
                let inAppTopBar = view.bounds.contains(localPoint)
                    && localPoint.x >= trafficLightsMaxX
                    && self.canTrigger()

                if inNativeTitlebar || inAppTopBar {
                    self.onDoubleClick(window)
                    return nil
                }
                return event
            }
        }

        func detach() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }

        deinit {
            detach()
        }
    }

    private final class PassthroughView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }
    }
}
