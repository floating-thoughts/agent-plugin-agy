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

Requirements: Windows with Windows PowerShell 5.1 (built in), or macOS or Linux with `sh` and `curl`. The MCP server
entry in `mcp_config.json` starts the Windows script; on macOS and Linux the hooks work, and the tools need the
POSIX entry from the section below.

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

## macOS and Linux tools

Antigravity takes one command per MCP server, so the shipped entry runs PowerShell. On macOS or Linux, add this
server to `~/.gemini/config/mcp_config.json` (or the workspace's `.agents/mcp_config.json`):

```
{"mcpServers": {"agent-services": {"command": "sh",
  "args": ["~/.gemini/config/plugins/agent-services/hooks/as.sh", "mcp", "antigravity"]}}}
```

with `~` written out as your home folder.

## Uninstall

Sign out first (`logout` above), then run `agy plugin uninstall agent-services`.
