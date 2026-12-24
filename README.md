<h1 align="center">claude-remote-coding</h1>

<p align="center"><strong><em>DO YOU GUYS NOT HAVE PHONES?</em></strong></p>

<p align="center">
  <img src="docs/images/do-you-guys-not-have-phones.png" alt="DO YOU GUYS NOT HAVE PHONES?" width="100%">
</p>

A [Claude Code](https://docs.claude.com/en/docs/claude-code) plugin that opens — and closes — background **Remote Control** sessions by voice or text, with no stolen window focus, so you can drive them from the Claude mobile app / claude.ai/code. Just tell your agent *"open a new session"* and a fresh, independent session spins up in the background (windowless on Windows, or a detached `tmux` session on Linux/WSL) and shows up in your mobile/web session list, ready to drive from your phone.

## Install (Claude Code plugin)

Add the marketplace first — on its own line. Don't paste an install line in the same message (it gets swallowed into this one as a bad repo argument and the clone fails).

```
/plugin marketplace add Zun-RZ/claude-remote-coding
```

### Install Two Plugins

Install either or both

- **`remote-tabs`** — open or close a background remote-control session by chatting in plain language (e.g. *"open a new session"*); start it on your PC and drive it from your phone (Claude mobile app).
  ```
  /plugin install remote-tabs@claude-remote-coding
  ```
- **`selection-is-all-you-need`** — It sends a notification to your phone at the end of every turn. Also, it will help with your decision.  
&emsp;If an explicit stop signal (종료, 그만, stop, exit, etc.) is given, it skips the AskUserQuestion.
  ```
  /plugin install selection-is-all-you-need@claude-remote-coding
  ```

No per-project setup — nothing is copied into your repo.

> Heads up: `selection-is-all-you-need` ships a forced output style, so it
> overrides any custom output style you've selected (your coding instructions
> are preserved via `keep-coding-instructions`). If two forced-style plugins
> are enabled, the first one loaded wins.

## Example use cases

**`remote-tabs`**

- From your phone, say *"open a new background session for this project"* and a detached session spins up (windowless on Windows, `tmux` on Linux/WSL) that you pick up on claude.ai/code.
- Walk away from your desktop and keep long-running work (builds, refactors) going in the background, fully driven from the mobile app.
- End the session you're currently in with plain language — just say *"close this session."*
- Launch several tasks as independent sessions and switch between them like tabs on your phone.

**`selection-is-all-you-need`**

- Hand off a task from mobile and get the end-of-turn options delivered as a push, so you never miss when Claude needs you.
- During long-running work, get an actionable selection prompt instead of a silent text reply that leaves you unaware.
- Questions and options are generated in your own language and answered with a single tap on your phone.

## First open a session locally, then go mobile

You can't bootstrap from a cold start on your phone: opening a session needs a Claude Code agent already running to execute the command. So **start your first session on the desktop the normal way** (`claude`), then from that session ask it to *"open a new session"*. From then on every running session — including ones you opened remotely — can spawn more, so you can keep adding tabs straight from the mobile app.

## Usage

Just ask your agent, in any project:

> open a new session

(or *"open a new remote tab"*, *"open a session I can drive from my phone"*, …)

Claude picks the `open-remote-tab` skill automatically and starts a new background remote-control session. Each invocation starts a **new, independent** session, so multiple can run side by side for the same project.

- **Windows:** **no window** by default — a `pywinpty` ConPTY host runs the session headless. Set **`REMOTE_TABS_WINDOW=1`** to open a console window you can type into locally (see [Window mode](#window-mode-type-locally-remote_tabs_window)). The no-`pywinpty` fallback uses a minimized terminal. Close sessions with `close-remote-tab`, not by hand.
- **Linux / WSL / macOS:** a **detached `tmux`** session named `claude-remote-<project>-<sec>-<pid>`.

The session exits by itself when `claude` ends.

### Window mode (type locally): `REMOTE_TABS_WINDOW`

By default a session runs **headless (no window)** — you drive it from your phone.
Set the **`REMOTE_TABS_WINDOW`** environment variable to instead open a **console
window** for the session, so you can also type into it directly on the PC (arrow
keys, Ctrl-C, and **Korean / IME** input all work). Opt-in, Windows-only.

- **On:** `1`, `true`, `yes`, `on` (any value that isn't an off-word).
- **Off (default):** unset, empty, or `0` / `false` / `no` / `off`.

Set it persistently — new sessions pick it up after you restart Claude Code. From
a session prompt, use the `!` prefix:

```
! setx REMOTE_TABS_WINDOW 1      # on   (setx REMOTE_TABS_WINDOW 0 to turn off)
```

…or inline for a single tab (takes effect immediately, no restart):

```
REMOTE_TABS_WINDOW=1 open-remote-tab
```

…or, from your phone, just **say it** — e.g. *"open the session in a window"* /
*"창 열어서 세션 열어줘"*. The `open-remote-tab` skill recognizes the request and
launches that one session with `REMOTE_TABS_WINDOW=1`.

> **Limitation — the window opens *normally*, not minimized.** The launcher can't
> reliably open the console minimized across terminal hosts: **Windows Terminal**
> (the Windows 11 default) ignores the minimized request and shows a normal window
> that takes focus when it opens. Expect a normal window — minimize it by hand if
> you want.

### Closing a session

Background sessions pile up. To clear the one you're in, just say:

> close this session

(or *"end this session"*, *"이 세션 종료"*, …)

Claude picks the `close-remote-tab` skill, asks for **one** confirmation (terminating drops the connection and no result comes back — on mobile it shows as a disconnect), and on `종료`/confirm ends the current session. It only ever closes the session you're in, never others.

**Skip the confirmation — `#@stop#@`:** send the exact keyword `#@stop#@` as the main content of a message and the session closes **immediately**, with no confirmation prompt. Use this when you're sure and don't want the extra tap, or when plain phrasing like "close this session" gets misread as just ending the current task. The keyword is deliberately odd so it won't fire by accident; it only triggers a fast close when it's the main thing you sent (not buried inside an unrelated message).

> Reliably ends sessions started with `open-remote-tab`; a plain `claude` in a terminal tab may restart after closing.

## Permissions: approve once at the top level

`open-remote-tab` runs through the Bash tool, so its first use prompts for permission. The simplest and safest approach is to **approve it once at a top-level folder** — you stay in control of what's allowed. There's intentionally no setup step that wires `permissions.defaultMode = auto` for you; whether to turn `auto` mode on is left to you.

## First run in a new folder: trust it

When you open a session in a folder Claude Code hasn't opened before, the new background session pauses on a one-time **"Do you trust the files in this folder?"** prompt. Approve it (from the mobile app / web) before the session can start working.

## Requirements

- [Claude Code](https://docs.claude.com/en/docs/claude-code) CLI (`claude` on your `PATH`)
- **Windows:** PowerShell 5.1 or 7+, plus Git Bash (bundled with Git for Windows — the plugin's entry point runs through the Bash tool). *For the default no-window (headless) mode:* Python 3 + `pywinpty` (one-time `scripts/setup-bridge.ps1`); without it, sessions fall back to a minimized window.
- **Linux / WSL / macOS:** `tmux`

## Note: local transcripts (corrected 2026-10-17)

> **Correction (2026-10-17, remote-tabs 1.6.2).** This section used to say: *"A remote-control session opened this way is **not** persisted to local storage — the conversation lives only on claude.ai/code (web), and the local file is an empty stub (so `claude --resume` won't reopen the transcript)."* That was wrong.
>
> A `--remote-control` session is saved locally like any other session (`~/.claude/projects/<cwd>/<session-id>.jsonl`). Transcripts went missing only when the launcher ran inside a Claude Code tool shell (e.g. the open-remote-tab skill, or a script a Claude session runs): the session inherits `CLAUDE_CODE_CHILD_SESSION=1`, and Claude Code treats such a session as *nested* and turns transcript saving off. Since 1.6.2, `pty_host.py` sets `CLAUDE_CODE_FORCE_SESSION_PERSISTENCE=1` for the session it spawns, so Windows bridge sessions (headless and window mode) are saved and resumable. The Windows no-pywinpty fallback and the Linux/macOS tmux path were not changed or measured.

## Skills

| Skill | Purpose |
|---|---|
| `open-remote-tab` | Start one background remote-control session for the current project |
| `close-remote-tab` | End the current session (after one confirmation, or instantly with the `#@stop#@` keyword) — keeps zombie sessions from piling up |

## Inbox lines (keystroke bridge)

Each session has an inbox file (`$CLAUDE_BRIDGE_INBOX`); the bridge injects every newly completed line into the session as keystrokes.

- One completed line (ending in `\n`) is one injection; the submit CR is sent separately.
- A line starting with `/` or `!` is preceded by ESC (it closes an open modal so the command reaches the prompt) — that ESC also interrupts a running turn.
- Since 1.7.0, a line starting with `{no-esc}` is injected without that ESC and the prefix is stripped (`{no-esc}/wake` → `/wake`). Use it when a turn may be running: Claude Code queues the command and runs it after the turn. Elsewhere in a line the prefix is plain text. Bridges before 1.7.0 type the prefix literally — check the version (the cache folder name) before using it.
- Scope: Windows ConPTY host (`pty_host.py`) only — the tmux bridge (`bridge.sh`, Linux/macOS) does not know the prefix and submits it as literal text.
- `send-key` does not take the prefix: a line starting with `{no-esc}` is refused (exit 3), so the prefix cannot carry a command such as `/resume` past its interactive-UI guard. Write the inbox file directly when you need the prefix.

## How it works

`bin/open-remote-tab` and `bin/close-remote-tab` are single POSIX entry points exposed on the Bash tool's `PATH`. Each detects the OS via `uname`:

- **open — Windows** (Git Bash) → hands off to `scripts/open-remote-tab.ps1`. With `pywinpty` it launches `scripts/pty_host.py`, which owns a headless ConPTY around `claude --remote-control` (no window); without it, it falls back to a minimized PowerShell window. **Linux / macOS** → creates the detached `tmux` session.
- **close — Windows** → `scripts/close-remote-tab.ps1` walks up the process tree to the current `claude.exe`/`node.exe`. In a windowless (ConPTY bridge) session it schedules a graceful `/exit` instead of a kill: a detached helper types `/exit` through the bridge inbox once the turn has ended, so the session moves to the **Archived** tab — a session whose `claude` process is killed stays in the session list. If `/exit` stops at the "Exit and stop tasks?" dialog (a scheduled task or background command is left), or the session never goes idle within 5 minutes, the helper ends the bridge host instead; `claude` then shuts down by itself and is archived too. Without the bridge (minimized fallback window) it terminates the process as before. **Linux / macOS** → kills the current `tmux` session, or walks up to the current `claude`/`node` process when not in `tmux`.

## License

MIT — see [LICENSE](LICENSE).
