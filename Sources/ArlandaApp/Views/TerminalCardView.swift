import SwiftUI
import ArlandaIPC

/// A single shadcn-styled terminal card wrapping a live SwiftTerm session.
struct TerminalCardView: View {
    @ObservedObject var session: TerminalSession
    let index: Int
    let isFocused: Bool
    let isExpandedOverlay: Bool
    let isHostedInOverlayElsewhere: Bool
    var isDraggable: Bool = false
    var onDragStart: (() -> Void)? = nil

    let onFocus: () -> Void
    let onToggleExpand: () -> Void
    let onClose: () -> Void

    @State private var isEditingTitle = false
    @State private var draftTitle = ""
    @State private var isHeaderHovered = false

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            ShadcnSeparator()
            terminalBody
        }
        .background(ShadcnTheme.background)
        .clipShape(RoundedRectangle(cornerRadius: ShadcnTheme.radiusMd, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: ShadcnTheme.radiusMd, style: .continuous)
                .strokeBorder(borderColor, lineWidth: borderWidth)
        )
        .shadow(
            color: shadowColor,
            radius: isExpandedOverlay ? 24 : (session.effectiveStatus == .waiting ? 8 : 2),
            x: 0,
            y: isExpandedOverlay ? 10 : 1
        )
        .contentShape(RoundedRectangle(cornerRadius: ShadcnTheme.radiusMd, style: .continuous))
        .onTapGesture {
            onFocus()
        }
    }

    // MARK: - Card Header

    private var headerBar: some View {
        HStack(spacing: 7) {
            StatusDot(status: session.effectiveStatus)
                .help(session.effectiveStatus.label)

            if index <= 99 {
                Text("\(index)")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(ShadcnTheme.mutedForeground)
                    .padding(.horizontal, 3)
                    .frame(minWidth: 16, minHeight: 16)
                    .background(ShadcnTheme.background)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(ShadcnTheme.border, lineWidth: 1)
                    )
            }

            if isEditingTitle {
                TextField("Title", text: $draftTitle, onCommit: commitRename)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(ShadcnTheme.foreground)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(ShadcnTheme.background)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(ShadcnTheme.ring, lineWidth: 1)
                    )
                    .frame(maxWidth: 180)
                    .onExitCommand {
                        isEditingTitle = false
                    }
            } else {
                Text(session.title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(ShadcnTheme.foreground)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .onTapGesture(count: 2) {
                        draftTitle = session.title
                        isEditingTitle = true
                    }
                    .help("Double-click to rename")
            }

            Text(session.displayPath)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(ShadcnTheme.mutedForeground)
                .lineLimit(1)
                .truncationMode(.head)

            Spacer(minLength: 4)

            statusBadge

            if !session.isRunning {
                ShadcnButton(variant: .outline, size: .iconSm) {
                    session.restart()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 10.5, weight: .medium))
                }
                .help("Restart process")
            }

            ShadcnButton(variant: .ghost, size: .iconSm, action: onToggleExpand) {
                Image(systemName: isExpandedOverlay
                      ? "arrow.down.right.and.arrow.up.left"
                      : "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 10.5, weight: .medium))
            }
            .help(isExpandedOverlay ? "Collapse to grid (⌘D)" : "Expand overlay (⌘D)")

            if !isExpandedOverlay {
                ShadcnButton(variant: .ghost, size: .iconSm, action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                }
                .help("Close terminal (⌘W)")
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 32)
        .background(headerBackground)
        .contentShape(Rectangle())
        .cardHeaderDraggable(enabled: isDraggable, payload: session.id) {
            dragPreview
        }
        .onHover { hovering in
            isHeaderHovered = hovering
        }
    }

    private var dragPreview: some View {
        HStack(spacing: 6) {
            StatusDot(status: session.effectiveStatus)
            Text(session.title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(ShadcnTheme.foreground)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(ShadcnTheme.card)
        .clipShape(RoundedRectangle(cornerRadius: ShadcnTheme.radiusSm, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: ShadcnTheme.radiusSm, style: .continuous)
                .strokeBorder(ShadcnTheme.border, lineWidth: 1)
        )
        .onAppear {
            onDragStart?()
        }
    }

    @ViewBuilder
    private var statusBadge: some View {
        if let code = session.exitCode {
            ShadcnBadge(
                text: "exit \(code)",
                variant: code == 0 ? .neutral : .destructive
            )
        } else if session.effectiveStatus == .waiting {
            ShadcnBadge(text: "Waiting", variant: .warning)
        } else if session.effectiveStatus == .error {
            ShadcnBadge(text: "Error", variant: .destructive)
        } else if session.effectiveStatus == .done {
            ShadcnBadge(text: "Done", variant: .success)
        }
    }

    // MARK: - Terminal Body

    @ViewBuilder
    private var terminalBody: some View {
        if isHostedInOverlayElsewhere {
            VStack(spacing: 6) {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 16))
                    .foregroundStyle(ShadcnTheme.mutedForeground)
                Text("Expanded in overlay")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(ShadcnTheme.mutedForeground)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(ShadcnTheme.muted.opacity(0.45))
        } else {
            SwiftTermHostView(
                session: session,
                isFocused: isFocused,
                isOverlayHost: isExpandedOverlay
            )
                .padding(.horizontal, 4)
                .padding(.vertical, 3)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(ShadcnTheme.background)
        }
    }

    // MARK: - Helpers

    private func commitRename() {
        let trimmed = draftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            session.title = trimmed
            session.hasCustomTitle = true
            session.onStateChanged?()
        }
        isEditingTitle = false
    }

    private var headerBackground: Color {
        if session.effectiveStatus == .waiting {
            return ShadcnTheme.amberBg.opacity(0.65)
        }
        return ShadcnTheme.muted
    }

    private var borderColor: Color {
        switch session.effectiveStatus {
        case .waiting:
            return ShadcnTheme.amberRing
        case .error:
            return ShadcnTheme.destructive.opacity(0.8)
        default:
            return isFocused ? ShadcnTheme.ring : ShadcnTheme.border
        }
    }

    private var borderWidth: CGFloat {
        if session.effectiveStatus == .waiting || session.effectiveStatus == .error {
            return 1.5
        }
        return isFocused ? 1.5 : 1.0
    }

    private var shadowColor: Color {
        if isExpandedOverlay {
            return Color.black.opacity(0.35)
        }
        if session.effectiveStatus == .waiting {
            return ShadcnTheme.amberRing.opacity(0.22)
        }
        return Color.black.opacity(0.06)
    }
}

private extension View {
    @ViewBuilder
    func cardHeaderDraggable<Preview: View>(
        enabled: Bool,
        payload: String,
        @ViewBuilder preview: () -> Preview
    ) -> some View {
        if enabled {
            self.draggable(payload, preview: preview)
        } else {
            self
        }
    }
}
