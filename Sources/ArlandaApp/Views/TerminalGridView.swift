import SwiftUI
import UniformTypeIdentifiers
import ArlandaIPC

/// Dynamic, balanced grid of terminal cards:
/// - 1–4 terminals: single horizontal row filling full window height.
/// - 5+ terminals: balanced rows/columns with the last partial row stretching to fill full width.
/// Supports drag-and-drop card reordering and canvas zoom/scroll.
struct TerminalGridView: View {
    @ObservedObject var store: TerminalStore
    @State private var draggedSessionID: String? = nil

    private let gridSpacing: CGFloat = 8
    private let gridPadding: CGFloat = 10

    var body: some View {
        GeometryReader { viewport in
            let canvasWidth = max(viewport.size.width, viewport.size.width * store.zoomScale)
            let canvasHeight = max(viewport.size.height, viewport.size.height * store.zoomScale)

            ScrollView(
                store.zoomScale > 1.001 ? [.horizontal, .vertical] : [],
                showsIndicators: store.zoomScale > 1.001
            ) {
                gridContent
                    .padding(gridPadding)
                    .frame(width: canvasWidth, height: canvasHeight, alignment: .topLeading)
            }
            .gesture(
                MagnificationGesture()
                    .onChanged { value in
                        let clamped = min(max(value, 0.5), 2.5)
                        store.zoomScale = clamped
                    }
            )
        }
        .background(ShadcnTheme.canvas)
    }

    @ViewBuilder
    private var gridContent: some View {
        let rows = buildRows()
        VStack(spacing: gridSpacing) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, rowItems in
                HStack(spacing: gridSpacing) {
                    ForEach(rowItems, id: \.session.id) { item in
                        TerminalCardView(
                            session: item.session,
                            index: item.index,
                            isFocused: store.focusedSessionID == item.session.id && store.expandedSessionID == nil,
                            isExpandedOverlay: false,
                            isHostedInOverlayElsewhere: store.expandedSessionID == item.session.id,
                            onFocus: { store.focusTerminal(id: item.session.id) },
                            onToggleExpand: { store.toggleExpand(id: item.session.id) },
                            onClose: { store.closeTerminal(id: item.session.id) }
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .opacity(draggedSessionID == item.session.id ? 0.65 : 1.0)
                        .draggable(item.session.id) {
                            HStack(spacing: 6) {
                                StatusDot(status: item.session.effectiveStatus)
                                Text(item.session.title)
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
                                draggedSessionID = item.session.id
                            }
                        }
                        .dropDestination(for: String.self) { droppedIDs, _ in
                            defer { draggedSessionID = nil }
                            guard let sourceID = droppedIDs.first else { return false }
                            store.moveSession(fromID: sourceID, toID: item.session.id)
                            return true
                        } isTargeted: { _ in }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private struct IndexedSession {
        let index: Int
        let session: TerminalSession
    }

    private func buildRows() -> [[IndexedSession]] {
        let counts = GridLayoutCalculator.rowDistribution(count: store.sessions.count)
        var result: [[IndexedSession]] = []
        var cursor = 0
        for rowCount in counts {
            var row: [IndexedSession] = []
            for _ in 0..<rowCount {
                if cursor < store.sessions.count {
                    row.append(IndexedSession(index: cursor + 1, session: store.sessions[cursor]))
                    cursor += 1
                }
            }
            result.append(row)
        }
        return result
    }
}
