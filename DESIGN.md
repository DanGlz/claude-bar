# Claude Bar — design

Date: 2026-11-22 · Status: draft, awaiting approval

## Why
Claude desktop's Option+Space quick entry throws you into the full app after you ask.
You want quick general answers *in place*: ask, read, dismiss, never switch windows.

## Goals
- Global hotkey opens a small floating bar; answer streams into the same bar.
- Follow-ups continue the same conversation.
- Hides when it loses focus (or Esc). Hotkey toggles it.
- Session auto-resets after 5 min idle; **＋** button / ⌘N starts fresh any time.
- Runs on the existing Claude Code login — no API key.

## Non-goals
- Tools, file access, MCP connectors (Slack/Jira/etc.). Quick general Q&A only.
- Saved history, multiple chats, attachments/images.

## Anti-goals (failure even if it "works")
- Focus jumps to the Claude app or any other window.
- Feels slow: a cold 4s wait on every question.

## Approaches considered
1. **Native Swift app, single file, built with `swiftc`** ← picked.
   Full control of window placement/behaviour, tiny, no Xcode needed (Swift CLI tools are installed).
2. Alfred 5 workflow with Text View (Alfred is installed). Less code, but the window is Alfred's
   (centered, its own look), needs Powerpack, and idle reset / bottom placement are awkward.
3. Electron/Tauri. Same result as 1 with 100× the weight.

## Look
```
                (grows upward, max ~50% screen height, scrolls)
┌──────────────────────────────────────────────────┐
│ You: what's the difference between tee and xargs │
│ Claude: `tee` copies stdin to a file *and*…      │  ⧉ copy
├──────────────────────────────────────────────────┤
│ ✦  Ask a follow-up…            Sonnet ▾  [＋] ✕ │
└──────────────────────────────────────────────────┘
        bottom-center, ~640px wide, ~80px above the Dock
```
- Visual target: the light, minimal feel of ChatGPT's macOS launcher bar (your reference) —
  a pill-shaped input with almost no chrome; controls are small grey icons, not buttons.
  When an answer appears, a rounded card grows upward from the pill.
- Translucent panel (system vibrancy), soft shadow, follows light/dark mode.
- Answers render basic Markdown (bold, code, lists). ⧉ copies the last answer (also ⌘⇧C).
- Appears over full-screen apps and on every Space.

## How it works
- **Window:** floating `NSPanel`. While open, the bar is the active app (like Alfred/Raycast) so clipboard
  managers (Clipy, Maccy) paste into it; closing it calls `NSApp.hide`, which hands focus straight back to
  the app you were in. Hides when another regular app activates; menu-bar popups don't count.
  (A never-activating panel was tried first: Clipy's ⌘V then always landed in the app behind the bar.)
- **Hotkey:** Option+Space via Carbon `RegisterEventHotKey` (no Accessibility permission).
  You turn off Claude desktop's own quick-entry shortcut in its settings so they don't clash.
- **Engine:** one warm, long-lived process:
  `claude -p --input-format stream-json --output-format stream-json --include-partial-messages
   --model <selected> --tools "" --strict-mcp-config --setting-sources ""`
  Started at launch, so the ~4s startup (measured) is paid before you ask, not after.
  Each question is written to its stdin; tokens stream back into the bar.
  Same process = same conversation.
- **Reset:** 5 min with no question, or ＋/⌘N → kill the process, clear the bar, spawn a new warm one.
- **App shell:** no Dock icon; a tiny menu-bar ✦ with *New chat* and *Quit*. Launch at login via a LaunchAgent.

## Builder's calls (not discussed — change any)
- Model chip in the bar (`Sonnet ▾`): pick Haiku / Sonnet / Opus. Default Sonnet; your pick is
  remembered across launches. Switching model starts a new chat (respawns the warm process).
- Idle timeout 5 min, hotkey Option+Space, width 640px — constants at top of the file.
- Lives in one folder: a few Swift files + `build.sh` that produces `ClaudeBar.app`.
- Short system prompt for a quick-answer assistant replaces Claude Code's coding-agent prompt
  (better answers for general questions, less to process).

## Measured (2026-11-22)
- Cold `claude -p` one-word answer: 4.4s. Warm stream-json process, Sonnet: first token 0.7s, done 2.4s.
- One process keeps context across questions; each answer ends with a `{"type":"result"}` line.
