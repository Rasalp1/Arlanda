import SwiftUI
import ArlandaIPC

// MARK: - Shadcn Button

enum ShadcnButtonVariant {
    case primary
    case outline
    case ghost
    case destructive
}

enum ShadcnButtonSize {
    case sm
    case md
    case icon
    case iconSm
}

struct ShadcnButton<Label: View>: View {
    let variant: ShadcnButtonVariant
    let size: ShadcnButtonSize
    let action: () -> Void
    @ViewBuilder let label: () -> Label

    @State private var isHovered = false

    init(
        variant: ShadcnButtonVariant = .outline,
        size: ShadcnButtonSize = .sm,
        action: @escaping () -> Void,
        @ViewBuilder label: @escaping () -> Label
    ) {
        self.variant = variant
        self.size = size
        self.action = action
        self.label = label
    }

    var body: some View {
        Button(action: action) {
            label()
                .font(.system(size: fontSize, weight: .medium))
                .foregroundStyle(foregroundColor)
                .padding(.horizontal, horizontalPadding)
                .frame(minWidth: minWidth, minHeight: height)
                .frame(height: height)
                .background(backgroundColor)
                .clipShape(RoundedRectangle(cornerRadius: ShadcnTheme.radiusSm, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: ShadcnTheme.radiusSm, style: .continuous)
                        .strokeBorder(borderColor, lineWidth: hasBorder ? 1 : 0)
                )
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
    }

    private var fontSize: CGFloat {
        switch size {
        case .sm, .iconSm: return 12
        case .md, .icon: return 13
        }
    }

    private var height: CGFloat {
        switch size {
        case .sm: return 28
        case .md: return 32
        case .icon: return 28
        case .iconSm: return 22
        }
    }

    private var minWidth: CGFloat {
        switch size {
        case .icon: return 28
        case .iconSm: return 22
        case .sm, .md: return 0
        }
    }

    private var horizontalPadding: CGFloat {
        switch size {
        case .sm: return 10
        case .md: return 12
        case .icon, .iconSm: return 0
        }
    }

    private var hasBorder: Bool {
        variant == .outline
    }

    private var foregroundColor: Color {
        switch variant {
        case .primary:
            return ShadcnTheme.primaryForeground
        case .outline:
            return ShadcnTheme.foreground
        case .ghost:
            return isHovered ? ShadcnTheme.foreground : ShadcnTheme.mutedForeground
        case .destructive:
            return ShadcnTheme.destructive
        }
    }

    private var backgroundColor: Color {
        switch variant {
        case .primary:
            return isHovered ? ShadcnTheme.primary.opacity(0.9) : ShadcnTheme.primary
        case .outline:
            return isHovered ? ShadcnTheme.muted : ShadcnTheme.background
        case .ghost:
            return isHovered ? ShadcnTheme.accent.opacity(0.75) : .clear
        case .destructive:
            return isHovered ? ShadcnTheme.destructiveBg : .clear
        }
    }

    private var borderColor: Color {
        switch variant {
        case .outline:
            return isHovered ? ShadcnTheme.input : ShadcnTheme.border
        default:
            return .clear
        }
    }
}

// MARK: - Shadcn Menu Button

struct ShadcnMenuButton<Label: View, MenuContent: View>: View {
    let variant: ShadcnButtonVariant
    let size: ShadcnButtonSize
    @ViewBuilder let menuContent: () -> MenuContent
    @ViewBuilder let label: () -> Label

    @State private var isHovered = false

    init(
        variant: ShadcnButtonVariant = .primary,
        size: ShadcnButtonSize = .sm,
        @ViewBuilder content: @escaping () -> MenuContent,
        @ViewBuilder label: @escaping () -> Label
    ) {
        self.variant = variant
        self.size = size
        self.menuContent = content
        self.label = label
    }

    var body: some View {
        Menu {
            menuContent()
        } label: {
            label()
                .font(.system(size: fontSize, weight: .medium))
                .foregroundStyle(foregroundColor)
                .padding(.horizontal, horizontalPadding)
                .frame(minWidth: minWidth, minHeight: height)
                .frame(height: height)
                .background(backgroundColor)
                .clipShape(RoundedRectangle(cornerRadius: ShadcnTheme.radiusSm, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: ShadcnTheme.radiusSm, style: .continuous)
                        .strokeBorder(borderColor, lineWidth: variant == .outline ? 1 : 0)
                )
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
    }

    private var fontSize: CGFloat {
        switch size {
        case .sm, .iconSm: return 12
        case .md, .icon: return 13
        }
    }

    private var height: CGFloat {
        switch size {
        case .sm: return 28
        case .md: return 32
        case .icon: return 28
        case .iconSm: return 22
        }
    }

    private var minWidth: CGFloat {
        switch size {
        case .icon: return 28
        case .iconSm: return 22
        case .sm, .md: return 0
        }
    }

    private var horizontalPadding: CGFloat {
        switch size {
        case .sm: return 10
        case .md: return 12
        case .icon, .iconSm: return 0
        }
    }

    private var foregroundColor: Color {
        switch variant {
        case .primary:
            return ShadcnTheme.primaryForeground
        case .outline:
            return ShadcnTheme.foreground
        case .ghost:
            return isHovered ? ShadcnTheme.foreground : ShadcnTheme.mutedForeground
        case .destructive:
            return ShadcnTheme.destructive
        }
    }

    private var backgroundColor: Color {
        switch variant {
        case .primary:
            return isHovered ? ShadcnTheme.primary.opacity(0.9) : ShadcnTheme.primary
        case .outline:
            return isHovered ? ShadcnTheme.muted : ShadcnTheme.background
        case .ghost:
            return isHovered ? ShadcnTheme.accent.opacity(0.75) : .clear
        case .destructive:
            return isHovered ? ShadcnTheme.destructiveBg : .clear
        }
    }

    private var borderColor: Color {
        switch variant {
        case .outline:
            return isHovered ? ShadcnTheme.input : ShadcnTheme.border
        default:
            return .clear
        }
    }
}

// MARK: - Shadcn Badge

enum ShadcnBadgeVariant {
    case neutral
    case success
    case warning
    case destructive
}

struct ShadcnBadge: View {
    let text: String
    var variant: ShadcnBadgeVariant = .neutral

    var body: some View {
        Text(text)
            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
            .foregroundStyle(textColor)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(backgroundColor)
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: 1)
            )
    }

    private var textColor: Color {
        switch variant {
        case .neutral: return ShadcnTheme.mutedForeground
        case .success: return ShadcnTheme.emerald
        case .warning: return ShadcnTheme.amber
        case .destructive: return ShadcnTheme.destructive
        }
    }

    private var backgroundColor: Color {
        switch variant {
        case .neutral: return ShadcnTheme.muted
        case .success: return ShadcnTheme.emeraldBg
        case .warning: return ShadcnTheme.amberBg
        case .destructive: return ShadcnTheme.destructiveBg
        }
    }

    private var borderColor: Color {
        switch variant {
        case .neutral: return ShadcnTheme.border
        case .success: return ShadcnTheme.emerald.opacity(0.3)
        case .warning: return ShadcnTheme.amber.opacity(0.35)
        case .destructive: return ShadcnTheme.destructive.opacity(0.35)
        }
    }
}

// MARK: - Pulsing Status Dot

struct StatusDot: View {
    let status: TerminalStatus

    var body: some View {
        ZStack {
            // Static halo: a repeatForever pulse redraws the window every frame while any agent is active.
            if status == .active {
                Circle()
                    .fill(dotColor.opacity(0.3))
                    .frame(width: 12, height: 12)
            }
            Circle()
                .fill(dotColor)
                .frame(width: 7, height: 7)
        }
        .frame(width: 12, height: 12)
    }

    private var dotColor: Color {
        switch status {
        case .active: return ShadcnTheme.emerald
        case .waiting: return ShadcnTheme.amber
        case .idle: return ShadcnTheme.mutedForeground.opacity(0.55)
        case .done: return ShadcnTheme.mutedForeground
        case .error: return ShadcnTheme.destructive
        }
    }
}

// MARK: - Shadcn Input Field

struct ShadcnTextField: View {
    let label: String
    let placeholder: String
    @Binding var text: String
    var monospace: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(ShadcnTheme.foreground)

            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5, design: monospace ? .monospaced : .default))
                .foregroundStyle(ShadcnTheme.foreground)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(ShadcnTheme.background)
                .clipShape(RoundedRectangle(cornerRadius: ShadcnTheme.radiusSm, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: ShadcnTheme.radiusSm, style: .continuous)
                        .strokeBorder(ShadcnTheme.border, lineWidth: 1)
                )
        }
    }
}

// MARK: - Shadcn Divider

struct ShadcnSeparator: View {
    var vertical: Bool = false

    var body: some View {
        Rectangle()
            .fill(ShadcnTheme.border)
            .frame(width: vertical ? 1 : nil, height: vertical ? nil : 1)
    }
}
