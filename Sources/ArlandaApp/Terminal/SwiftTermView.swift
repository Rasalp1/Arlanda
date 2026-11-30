import SwiftUI
import AppKit
import SwiftTerm
import ArlandaIPC

/// Custom LocalProcessTerminalView subclass that reports live output activity,
/// bell alerts, focus clicks, and automatically adapts its Zinc palette to macOS Light/Dark mode.
final class ArlandaTerminalNSView: LocalProcessTerminalView {
    var onOutputActivity: ((_ hasBell: Bool) -> Void)?
    var onUserInput: (() -> Void)?
    var onMouseDownFocus: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configureAppearance()
        installOutputObserver()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configureAppearance()
        installOutputObserver()
    }

    private func installOutputObserver() {
        setProcessOutputHandler { [weak self] in
            DispatchQueue.main.async {
                self?.onOutputActivity?(false)
            }
        }
    }

    func configureAppearance() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        self.font = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
        self.nativeBackgroundColor = isDark
            ? NSColor.fromHex(0x09090B)
            : NSColor.fromHex(0xFFFFFF)
        self.nativeForegroundColor = isDark
            ? NSColor.fromHex(0xFAFAFA)
            : NSColor.fromHex(0x18181B)
        self.caretColor = isDark
            ? NSColor.fromHex(0xFAFAFA)
            : NSColor.fromHex(0x18181B)
        self.selectedTextBackgroundColor = isDark
            ? NSColor.fromHex(0x3F3F46)
            : NSColor.fromHex(0xE4E4E7)

        // Subtle shadcn Zinc-harmonized ANSI 16-color palette
        let paletteHex: [UInt32] = isDark
            ? [
                0x18181B, 0xF87171, 0x34D399, 0xFBBF24,
                0x60A5FA, 0xC084FC, 0x22D3EE, 0xE4E4E7,
                0x52525B, 0xFCA5A5, 0x6EE7B7, 0xFDE68A,
                0x93C5FD, 0xD8B4FE, 0x67E8F9, 0xFAFAFA
            ]
            : [
                0x18181B, 0xDC2626, 0x059669, 0xD97706,
                0x2563EB, 0x9333EA, 0x0891B2, 0x52525B,
                0x71717A, 0xEF4444, 0x10B981, 0xF59E0B,
                0x3B82F6, 0xA855F7, 0x06B6D4, 0x09090B
            ]

        let swiftTermColors = paletteHex.map { hex -> SwiftTerm.Color in
            let r = UInt16((hex >> 16) & 0xFF) * 257
            let g = UInt16((hex >> 8) & 0xFF) * 257
            let b = UInt16(hex & 0xFF) * 257
            return SwiftTerm.Color(red: r, green: g, blue: b)
        }
        self.installColors(swiftTermColors)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        configureAppearance()
    }

    override func bell(source: TerminalView, style: BellStyle) {
        super.bell(source: source, style: style)
        DispatchQueue.main.async { [weak self] in
            self?.onOutputActivity?(true)
        }
    }

    override func send(source: TerminalView, data: ArraySlice<UInt8>) {
        super.send(source: source, data: data)
        DispatchQueue.main.async { [weak self] in
            self?.onUserInput?()
        }
    }

    override func mouseDown(with event: NSEvent) {
        onMouseDownFocus?()
        super.mouseDown(with: event)
    }
}

/// Container NSView that ensures a reparented SwiftTerm view always lays out and redraws
/// properly when moving between the grid and the expanded overlay.
final class TerminalContainerNSView: NSView {
    weak var hostedTerminal: ArlandaTerminalNSView?
    var shouldFocusOnAttach: Bool = false

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        refreshHostedTerminal(force: true)
    }

    override func layout() {
        super.layout()
        refreshHostedTerminal()
    }

    /// `force` redraws the whole terminal; only needed after reparenting. Otherwise SwiftTerm
    /// redraws its own dirty rows, and a full redraw on every SwiftUI update is wasted work.
    func refreshHostedTerminal(force: Bool = false) {
        guard let termView = hostedTerminal, termView.superview === self else { return }
        let resized = !bounds.isEmpty && termView.frame != bounds
        if resized {
            termView.frame = bounds
        }
        if resized || force {
            termView.needsLayout = true
            termView.needsDisplay = true
        }
        if shouldFocusOnAttach, let window = self.window, window.firstResponder !== termView {
            if !(window.firstResponder is NSTextView) {
                window.makeFirstResponder(termView)
            }
        }
    }
}

/// Hosts a session's persistent ArlandaTerminalNSView inside SwiftUI without recreating the PTY
/// when the card moves in the grid or expands into the Cmd+D overlay.
struct SwiftTermHostView: NSViewRepresentable {
    let session: TerminalSession
    let isFocused: Bool
    let isOverlayHost: Bool

    private var shouldHostTerminal: Bool {
        isOverlayHost ? session.isHostedInOverlay : !session.isHostedInOverlay
    }

    func makeNSView(context: Context) -> TerminalContainerNSView {
        let container = TerminalContainerNSView(frame: .zero)
        container.wantsLayer = true
        container.shouldFocusOnAttach = isFocused
        attachTerminalIfOwned(to: container)
        return container
    }

    func updateNSView(_ nsView: TerminalContainerNSView, context: Context) {
        nsView.shouldFocusOnAttach = isFocused
        attachTerminalIfOwned(to: nsView)
        if shouldHostTerminal {
            nsView.refreshHostedTerminal()
        }
    }

    private func attachTerminalIfOwned(to container: TerminalContainerNSView) {
        guard shouldHostTerminal else { return }
        let termView = session.terminalView
        container.hostedTerminal = termView
        if termView.superview !== container {
            termView.removeFromSuperview()
            termView.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(termView)
            NSLayoutConstraint.activate([
                termView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                termView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                termView.topAnchor.constraint(equalTo: container.topAnchor),
                termView.bottomAnchor.constraint(equalTo: container.bottomAnchor)
            ])
            container.needsLayout = true
            container.layoutSubtreeIfNeeded()
            termView.needsDisplay = true
            DispatchQueue.main.async {
                container.refreshHostedTerminal(force: true)
            }
        }
    }
}
