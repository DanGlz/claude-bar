# Claude Bar

<img src="screenshot.png" width="696" alt="Claude Bar: asked to make 'send me the report now' polite, it answers 'Could you send me the report when you get a chance? Thanks!' Model picker and new chat, continue, copy and close icons on the right">

A small floating bar for quick Claude answers on macOS. Press **Option+Space**, ask, read the answer in place, press **Esc**. It never sends you to another window. Runs on your own Claude Code login, so there's no API key. See [DESIGN.md](DESIGN.md) for how it works.

## Requirements

| What | Why / how to check |
|---|---|
| **macOS 14 Sonoma or newer** | Uses an activation API added in macOS 14. Apple Silicon or Intel both work when you build from source. |
| **Xcode Command Line Tools** | Provides the Swift compiler. Install with `xcode-select --install` (the full Xcode app is not needed). Check: `swiftc --version`. |
| **Claude Code CLI, logged in** | The bar runs your `claude`. Check: `claude -p "hi"` answers in Terminal. It's found in `/opt/homebrew/bin`, `/usr/local/bin`, `~/.local/bin` or `~/.claude/local`. |
| **Option+Space free** | If the Claude desktop app uses Option+Space for quick entry, turn that off in its Settings → General. If the shortcut is taken, the bar tells you on launch. |

Not needed: an API key, Accessibility permission, or any other app. Clipboard managers (Clipy, Maccy, Alfred) work with it but are optional.

## Install

```bash
./build.sh install
```

This builds the app, copies it to `~/Applications/ClaudeBar.app`, adds a login item (`~/Library/LaunchAgents/local.claudebar.plist`) so it starts every time you log in, and starts it now. Run it again after changing the code to update the installed copy.

Other commands:
- `./build.sh` builds `ClaudeBar.app` in this folder without installing (try it with `open ClaudeBar.app`).
- `./build.sh uninstall` stops it and removes the app and login item.
- `./check.sh` runs the self-checks (`./check.sh --live` also asks Claude a real question).

## Use

| | |
|---|---|
| **Option+Space** | Open / close the bar |
| **Enter** | Ask (follow-ups continue the same chat) |
| **Shift+Enter** or **Option+Enter** | New line; the box grows up to 6 lines (pasted multi-line text keeps its lines too) |
| **Esc**, **✕**, clicking another app | Close; focus goes back to the app you were in |
| **Sonnet ▾** | Pick Haiku, Sonnet or Opus (remembered; switching starts a new chat) |
| **+** or **⌘N** | New chat (also happens after 5 idle minutes) |
| **Speech-bubble icon** | Continue: open the question in a new chat in the Claude desktop app |
| **Copy** or **⌘⇧C** | Copy the answer as plain text (no Markdown symbols) |
| **✦** in the menu bar | New chat · Quit |

+, continue and copy appear once you've asked something; the empty bar shows just the model and ✕.

## Sharing a prebuilt app

Building from source (above) is the easy path. If you send someone `ClaudeBar.app` directly instead:
- It only runs on the same kind of Mac and macOS version it was built on (this build: Apple Silicon, macOS 26).
- It's signed for local use only, not notarized, so macOS blocks it at first: right-click → **Open** → **Open**, or allow it in System Settings → Privacy & Security.
- It won't start at login unless they also run `./build.sh install` from the source folder.

Not affiliated with Anthropic.
