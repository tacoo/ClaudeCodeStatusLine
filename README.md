# Claude Code Status Line

A custom status line for [Claude Code](https://claude.com/claude-code) that displays token usage, rate limits, and remaining time in a compact line (wrapping onto two lines in narrow terminals).

## Screenshot

![Status Line Screenshot](screenshot.png)

## What it shows

| Segment | Description |
|---------|-------------|
| **CWD@Branch** | Current folder name and git branch (if in a repo) |
| **Tokens** | Used / total context window tokens (the total is derived from Claude Code's usage percentage, so it can be smaller than the model's window, e.g. `163k/400k` on a 1M model) |
| **% Used / Remain** | Context window usage percentage |
| **Cache** | Minutes until the prompt cache (context) expires, or `cold` once it has expired |
| **5h** | 5-hour rate limit usage with progress bar and remaining time |
| **7d** | 7-day rate limit usage with progress bar and remaining time |
| **Version** | Claude Code version (e.g., v2.1.80) |

Progress bars change color based on usage: green → orange → yellow → red.

When the terminal is too narrow for one line, the status line wraps: context info goes on the first line and rate limits on the second (and further lines if still too narrow). The width comes from the `COLUMNS` variable Claude Code passes to the script, so the layout adjusts the next time the status line refreshes after a resize.

`refreshInterval` (seconds) keeps the cache countdown ticking while Claude Code is idle; without it the status line only updates on new activity.

## Requirements

- `jq` — for JSON parsing
- `curl` — for fetching usage data from the Anthropic API
- Claude Code with OAuth authentication (Pro/Max subscription)

## Installation

### Quick setup (recommended)

Copy the contents of `statusline.sh` and paste it into Claude Code with the prompt:

> Use this script as my status bar

Claude Code will save the script and configure `settings.json` for you automatically.

### Manual setup (Linux / macOS)

1. Copy the script to your Claude config directory:

   ```bash
   cp statusline.sh ~/.claude/statusline.sh
   chmod +x ~/.claude/statusline.sh
   ```

   Or download directly from GitHub:

   ```bash
   curl -fsSL https://raw.githubusercontent.com/tacoo/ClaudeCodeStatusLine/main/statusline.sh -o ~/.claude/statusline.sh && chmod +x ~/.claude/statusline.sh
   ```

2. Add the status line config to `~/.claude/settings.json`:

   ```json
   {
     "statusLine": {
       "type": "command",
       "command": "~/.claude/statusline.sh",
       "refreshInterval": 30
     }
   }
   ```

3. Restart Claude Code.

### Manual setup (Windows PowerShell)

1. Copy the script to your Claude config directory:

   ```powershell
   Copy-Item statusline.ps1 "$env:USERPROFILE\.claude\statusline.ps1"
   ```

   Or download directly from GitHub:

   ```powershell
   Invoke-WebRequest -Uri "https://raw.githubusercontent.com/tacoo/ClaudeCodeStatusLine/main/statusline.ps1" -OutFile "$env:USERPROFILE\.claude\statusline.ps1"
   ```

2. Add the status line config to `%USERPROFILE%\.claude\settings.json`:

   ```json
   {
     "statusLine": {
       "type": "command",
       "command": "powershell -ExecutionPolicy Bypass -File \"%USERPROFILE%\\.claude\\statusline.ps1\"",
       "refreshInterval": 30
     }
   }
   ```

3. Restart Claude Code.

## License

MIT
