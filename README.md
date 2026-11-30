# Arlanda

**A control tower for your terminals.** Arlanda is a native macOS app that shows all your terminals side by side in one window and tells you which ones need you.

It is built for running many things at once, especially AI coding agents such as Claude Code, Codex, Gemini or Aider. Instead of cycling through tabs to find the agent that stopped to ask a question, you look at the grid: terminals that have gone quiet or rung the bell turn amber, and one click takes you to the next one.

- **Everything visible.** Real terminals in a grid that rebalances itself as you open and close them.
- **Knows who is waiting.** Each card shows whether it is running, waiting, idle, done or failed.
- **Picks up where you left off.** Reopening the app restores your terminals, their folders and running Claude Code sessions.
- **Scriptable.** The `arlanda` command opens and controls terminals from scripts, or from the agents themselves.
- **Local.** No account or telemetry, and the app makes no network requests of its own.

## Contents

[Requirements](#requirements) · [Install and run](#install-and-run) · [Using the app](#using-the-app) · [Presets](#presets) · [Command line](#command-line) · [How it works](#how-it-works) · [Security and privacy](#security-and-privacy) · [Limitations](#limitations) · [Development](#development)

## Requirements

- macOS 14 (Sonoma) or later to run
- Swift 6.2 or later to build (Xcode 26 includes it), as required by SwiftTerm

## Install and run

There are no prebuilt downloads, so you build it from source. From the project folder:

```bash
./scripts/bundle.sh
open dist/Arlanda.app
```

The first build downloads the dependencies. The script creates:

| Output | What it is |
| --- | --- |
| `dist/Arlanda.app` | The app. Drag it to `/Applications` if you like. |
| `dist/arlanda` | The command-line tool. |

To use the command-line tool from anywhere, link it into a folder on your `PATH`:

```bash
sudo mkdir -p /usr/local/bin
sudo ln -sf "$(pwd)/dist/arlanda" /usr/local/bin/arlanda
```

To run without packaging, use `swift run Arlanda` for the app and `swift run arlanda-cli list` for the tool.

## Using the app

Arlanda opens with one shell in your home folder. Press `⌘N` for another, which starts in the same folder as the focused terminal. Press `⌘⇧N` to choose a title, folder and startup command first.

**Layout.** One to four terminals share a single row. From five up, they form a balanced grid, and the last row stretches to fill the width (five become 3 + 2). Drag a card onto another to reorder them.

**Cards.** Each card's header shows its status, number, title, folder and controls. Double-click a title to rename it. When a command finishes, its card stays open with the exit code and a restart button. A plain shell that exits cleanly closes its card.

**Finding what needs you.** When terminals are waiting, an amber "waiting" badge appears in the top bar. Click it to jump through them.

**Focus on one.** `⌘D` expands the focused terminal over the whole window. Press it again, or click outside, to return to the grid.

**Zoom.** Zoom in up to 250%, by shortcut or pinch, and scroll around the grid. Double-click the top bar to make the window fill the screen, and again to restore it.

**Quitting.** Closing the window quits the app. If agents appear to be running, Arlanda lists them and asks first.

### Keyboard shortcuts

| Shortcut | Action |
| --- | --- |
| `⌘N` | New terminal |
| `⌘⇧N` | New terminal with title, folder and startup command |
| `⌘W` | Close the focused terminal (no confirmation) |
| `⌘D` | Expand or collapse the focused terminal |
| `⌘1`–`⌘9` | Focus terminal 1–9 |
| `⌘←` `⌘→` `⌘↑` `⌘↓` | Move focus around the grid |
| `⌘+` / `⌘-` | Zoom in / out |
| `⌘0` | Fit the grid to the window |

### Statuses

| Status | Meaning |
| --- | --- |
| `active` | Producing output |
| `waiting` | Rang the bell, or produced output and went quiet while you were elsewhere |
| `idle` | Nothing happening, or you have already looked |
| `done` | Its command finished with exit code 0 |
| `error` | It exited with a non-zero code |

## Presets

Add folders you use often to the **New Terminal** menu by creating `~/Library/Application Support/Arlanda/presets.json`:

```json
[
  { "id": "backend", "name": "Backend", "icon": "server.rack", "path": "~/Projects/backend" },
  { "id": "website", "name": "Website", "icon": "globe", "path": "~/Projects/website" }
]
```

| Field | Meaning |
| --- | --- |
| `id` | Any unique string |
| `name` | Menu label and terminal title |
| `icon` | An [SF Symbol](https://developer.apple.com/sf-symbols/) name |
| `path` | Folder to open |

Restart Arlanda after editing the file. If the file is invalid, Arlanda ignores it and logs the reason to the system log.

## Command line

The `arlanda` tool controls the running app.

| Command | What it does |
| --- | --- |
| `arlanda spawn [--title T] [--cwd DIR] [--cmd COMMAND]` | Open a terminal and print its ID. Uses the current folder by default. |
| `arlanda list [--json]` | List terminals (`ls` also works) |
| `arlanda status [id] <status>` | Set a status by hand: `active`, `waiting`, `idle`, `done` or `error` |
| `arlanda status [id] auto` | Return to automatic status |
| `arlanda rename [id] <title>` | Rename a terminal |
| `arlanda focus [id]` | Focus a terminal and bring the app forward |
| `arlanda close [id]` | Close a terminal |

Short flags are `-t`, `-d` and `-c`. A status set by hand stays until you run `status auto`.

Inside an Arlanda terminal, `$ARLANDA_TERMINAL_ID` is set for you, so you can leave out the ID. When renaming without an ID, put the title in quotes.

Open three agents on one project:

```bash
cd ~/Projects/myapp
arlanda spawn --title "Auth"  --cmd "claude"
arlanda spawn --title "Tests" --cmd "codex"
arlanda spawn --title "Dev server" --cmd "npm run dev"
```

Flag the result of a long job, from inside an Arlanda terminal:

```bash
if npm test; then arlanda status done; else arlanda status error; fi
```

## How it works

```mermaid
flowchart LR
    CLI["arlanda CLI"] -- "JSON over Unix socket" --> Server["IPCSocketServer"]
    UI["SwiftUI window"] --> Store["TerminalStore"]
    Server --> Store
    Store --> Sessions["TerminalSession (one per card)"]
    Sessions --> Term["SwiftTerm view + shell process"]
    Store <--> File[("sessions.json")]
    Sessions --> Detector["AgentProcessDetector"]
```

**Terminals.** Each card is a [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) terminal attached to a real shell process. Plain terminals run your `$SHELL` as a login shell; startup commands run as `$SHELL -l -i -c "<command>"`. A terminal's view moves between the grid and the expanded overlay without restarting the process.

**Status detection.** Arlanda watches when output happens, not what it says. Output makes a terminal `active`. After about 2.5 quiet seconds it becomes `idle` if focused, or `waiting` if not. A bell makes it `waiting` immediately, and focusing it or typing clears that. This works with any program, but it is a heuristic: a slow, silent build looks the same as an agent waiting for an answer. Scripts that know better can use `arlanda status`.

**Agent detection.** Arlanda walks the process tree under each shell and compares executables and arguments with a list of known agents, including those launched through `node`, `npx`, `python`, `uvx` and similar. This decides when to warn before quitting and which Claude sessions can be resumed. The list is in [`AgentProcessDetector.swift`](Sources/ArlandaIPC/AgentProcessDetector.swift).

**Saving and restoring.** The layout is saved to `~/Library/Application Support/Arlanda/sessions.json` as it changes and when you quit: titles, folders, startup commands, order, focus and zoom. On the next launch:

- plain terminals open in their last folder
- startup commands **run again**
- terminals that were running Claude Code continue with `claude --resume <session>`, or `claude --continue` if no session ID was found

Arlanda finds the Claude session ID from the process arguments, then from `~/.claude/sessions`, then from the newest session in `~/.claude/projects` for that folder. It reads those files and never changes them.

**CLI protocol.** The app listens on `/tmp/arlanda-<uid>.sock`. Each connection carries one JSON request on one line and gets one line back, so you can talk to it without the CLI:

```bash
echo '{"command":"list"}' | nc -U "/tmp/arlanda-$(id -u).sock"
```

Set `ARLANDA_SOCKET` for both the app and the CLI to use another path. Arlanda sets it inside its own terminals.

## Security and privacy

- The app is **not sandboxed**: terminals have the same access as you.
- The control socket is limited to your user account, but **any process running as you can use it to run commands** in a new terminal. Keep this in mind if you give a sandboxed agent access to the socket.
- The socket has a predictable name in `/tmp`. On a shared Mac, another user could create it first and receive your CLI's requests. Use `ARLANDA_SOCKET` to put it in a private folder.
- Startup commands are stored as plain text and re-run at launch. **Don't put secrets in them**, and avoid commands that aren't safe to repeat, such as deploys.
- Terminal output is not saved.

## Limitations

- Scrollback is not restored.
- Only Claude Code sessions are resumed. Other agents are detected, but not resumed.
- Run one copy at a time. A second copy has no CLI control, but still restores and saves the same terminals.
- Zooming below 100% does not shrink the grid.
- Local builds are not notarized. Copies downloaded from elsewhere will trigger a Gatekeeper warning.

## Development

```bash
swift build
swift test
```

| Path | Contents |
| --- | --- |
| `Sources/ArlandaApp` | The app: views, theme, terminal sessions and socket server |
| `Sources/ArlandaCLI` | The command-line tool |
| `Sources/ArlandaIPC` | Shared code: protocol, agent detection, saving and grid layout |
| `Tests/ArlandaTests` | Tests for the shared code |
| `scripts/bundle.sh` | Builds the app and the tool into `dist/` |

The CLI builds as `arlanda-cli` and is renamed when packaged, because `arlanda` and `Arlanda` would be the same file on a case-insensitive disk.

The interface uses a [shadcn/ui](https://ui.shadcn.com)-inspired Zinc palette and follows the macOS light or dark appearance.

## License

[MIT](LICENSE)
