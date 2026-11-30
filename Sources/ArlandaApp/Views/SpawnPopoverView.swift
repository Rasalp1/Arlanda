import SwiftUI
import AppKit

/// Shadcn-styled quick-spawn popover for launching a terminal with a custom title, directory, or command.
struct SpawnPopoverView: View {
    @ObservedObject var store: TerminalStore
    @Environment(\.dismiss) private var dismiss

    @State private var title: String = ""
    @State private var cwd: String = ""
    @State private var command: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("New Terminal")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(ShadcnTheme.foreground)
                Text("Launch a shell or agent in a specific directory.")
                    .font(.system(size: 12))
                    .foregroundStyle(ShadcnTheme.mutedForeground)
            }

            ShadcnSeparator()

            VStack(alignment: .leading, spacing: 10) {
                ShadcnTextField(
                    label: "Title (optional)",
                    placeholder: "e.g. Claude — Auth Refactor",
                    text: $title
                )

                VStack(alignment: .leading, spacing: 5) {
                    Text("Working Directory")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(ShadcnTheme.foreground)

                    HStack(spacing: 6) {
                        TextField("~/Projects/...", text: $cwd)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5, design: .monospaced))
                            .foregroundStyle(ShadcnTheme.foreground)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(ShadcnTheme.background)
                            .clipShape(RoundedRectangle(cornerRadius: ShadcnTheme.radiusSm, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: ShadcnTheme.radiusSm, style: .continuous)
                                    .strokeBorder(ShadcnTheme.border, lineWidth: 1)
                            )

                        ShadcnButton(variant: .outline, size: .sm, action: chooseFolder) {
                            Image(systemName: "folder")
                        }
                        .help("Choose folder")
                    }
                }

                ShadcnTextField(
                    label: "Startup Command (optional)",
                    placeholder: "e.g. claude, codex, npm run dev",
                    text: $command,
                    monospace: true
                )
            }

            HStack {
                Spacer()
                ShadcnButton(variant: .ghost, size: .sm) {
                    store.showSpawnPopover = false
                    dismiss()
                } label: {
                    Text("Cancel")
                }

                ShadcnButton(variant: .primary, size: .sm, action: submit) {
                    HStack(spacing: 5) {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .semibold))
                        Text("Spawn")
                    }
                }
                .keyboardShortcut(.return, modifiers: [.command])
            }
        }
        .padding(16)
        .frame(width: 340)
        .background(ShadcnTheme.popover)
        .onAppear {
            if cwd.isEmpty {
                cwd = store.focusedSession?.cwd ?? FileManager.default.homeDirectoryForCurrentUser.path
            }
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: (cwd as NSString).expandingTildeInPath)
        if panel.runModal() == .OK, let url = panel.url {
            cwd = url.path
        }
    }

    private func submit() {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedCwd = cwd.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedCmd = command.trimmingCharacters(in: .whitespacesAndNewlines)

        store.spawnTerminal(
            title: trimmedTitle.isEmpty ? nil : trimmedTitle,
            cwd: trimmedCwd.isEmpty ? nil : trimmedCwd,
            command: trimmedCmd.isEmpty ? nil : trimmedCmd
        )
        store.showSpawnPopover = false
        dismiss()
    }
}
