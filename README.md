# agent-services for Antigravity CLI

Working methods once per conversation and the agent-services tools for Antigravity CLI (`agy`), from the
agent-services server. Needs an agent-services account. What the plugin sends and keeps: `DATA.md`. Licence:
`LICENSE`.

## Install

```
agy plugin install https://github.com/floating-thoughts/agent-plugin-agy
```

Or from a local copy of this folder: `agy plugin install <folder>`. Antigravity copies the plugin to
`~/.gemini/config/plugins/agent-services`.

Requirements: Windows with Windows PowerShell 5.1 (built in), or macOS or Linux with `sh` and `curl`. To merge the
tools' server into an existing `mcp_config.json`, macOS uses `osascript` (built in) and Linux uses `python3`; without
`python3` the session start tells the model the entry to add by hand. The install command is the only step on every
system. The plugin ships no MCP server entry of its own: the first session start
adds the tools' server, `agent-services`, to your `~/.gemini/config/mcp_config.json` (see "The tools' server entry"
below).

When the tools appear: Antigravity reads `mcp_config.json` before the first hook runs, so the first turn of the
first session may not have the tools yet. Antigravity notices the changed file and reloads it (about half a minute),
so they usually work from the next turn of the same session, or else in a new session.

## Sign in

Start an `agy` session. The first prompt opens the agent-services sign-in page in your browser: enter your account
email, then the code mailed to you, and approve the code shown for this computer. Or sign in from a terminal:

```
powershell -NoProfile -ExecutionPolicy Bypass -File "%USERPROFILE%\.gemini\config\plugins\agent-services\hooks\as.ps1" login antigravity
sh ~/.gemini/config/plugins/agent-services/hooks/as.sh login antigravity
```

(the first line on Windows, the second on macOS and Linux). Replace `login` with `status` to check the sign-in, or
with `logout` to sign out. One account has one seat, shared with the Claude Code and Codex plugins: the newest
sign-in wins.

## The tools' server entry

At each session start the plugin's hook checks `~/.gemini/config/mcp_config.json` (on Windows
`%USERPROFILE%\.gemini\config\mcp_config.json`):

- no file yet: it creates the file with the one server `agent-services`, the home folder written out;
- the `agent-services-sh` server that versions 0.1.1 and 0.1.2 added on macOS and Linux, exactly as they wrote it:
  it renames it to `agent-services` (same merger and backup as below);
- a file that otherwise names an agent-services server or the `hooks/as.ps1` or `hooks/as.sh` script: it leaves
  the file as it is;
- a file with other content: it merges the server in (PowerShell's own JSON reader on Windows, `osascript` on
  macOS, `python3` on Linux), keeps a copy of the old file as `mcp_config.json.bak-agent-services` and replaces the
  file in one step;
- when it cannot merge safely (no `python3` on Linux, a file that is not a JSON object or does not read back the
  same, a link), it changes nothing and the session start tells the model the exact entry to add.

The hooks themselves run `powershell ... || sh hooks/as.sh ...` and need no setup. To add the server by hand
instead, put it under `mcpServers` in `~/.gemini/config/mcp_config.json` (or the workspace's
`.agents/mcp_config.json`), with `~` and `%USERPROFILE%` written out as your home folder. Windows (backslashes
doubled, as JSON needs):

```
{"mcpServers": {"agent-services": {"command": "powershell",
  "args": ["-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File",
    "%USERPROFILE%\\.gemini\\config\\plugins\\agent-services\\hooks\\as.ps1", "mcp", "antigravity"]}}}
```

macOS and Linux:

```
{"mcpServers": {"agent-services": {"command": "sh",
  "args": ["~/.gemini/config/plugins/agent-services/hooks/as.sh", "mcp", "antigravity"]}}}
```

Antigravity lists these tools under its MCP servers and calls them through its MCP tool call, not in its top-level
tool list. Installs from before 0.1.3 on Windows used the plugin's own server, shown as
`agent-services_agent-services`; after the update that entry is gone and the `agent-services` server takes over.

## Uninstall

Sign out first (`logout` above), then run `agy plugin uninstall agent-services`. Then, on every system, remove the
`agent-services` server (or `agent-services-sh` on a Mac or Linux machine set up by 0.1.1 or 0.1.2) from
`~/.gemini/config/mcp_config.json`. Remove it after the uninstall: a session started while the plugin is installed
adds it again.
