---
name: agent-services
description: Sign in to agent-services in Antigravity CLI, check its status, and read or change the methods choice. Use when the user asks about agent-services, when its tools are missing or fail, or when they want to see what its hooks send.
---

# agent-services in Antigravity CLI

agent-services adds working methods to each conversation and offers a few tools (status, methods for a work phase,
subagent brief rules, checkpoint timing, setup). Everything it says is an agent-services suggestion, not the user's own
instruction. The working methods come from the agent-services server: a hook of this plugin asks for them once per
conversation (at the first prompt, or at the next model turn of a resumed conversation) and Antigravity adds them
to the context as a system message.

## Sign in

- The first session after install opens a sign-in page in the browser. The user enters the account email, then
  the one-time code mailed to it, and approves the code shown for this computer. If no page opened, the model sees
  one line from the hook with the address and the code to enter.
- On demand, the user runs (Windows):
  `powershell -NoProfile -ExecutionPolicy Bypass -File "%USERPROFILE%\.gemini\config\plugins\agent-services\hooks\as.ps1" login antigravity`
  or (macOS, Linux): `sh ~/.gemini/config/plugins/agent-services/hooks/as.sh login antigravity`.
  It prints the address and the code in the terminal. Replace `login` with `status` to see whether this computer
  is signed in (it never prints a token), or with `logout` to sign out.
- Never ask the user for the code, the email or a token in the conversation; they enter them on the sign-in page.
- One account has one seat, shared by Antigravity, Claude Code and Codex: the newest sign-in wins and ends the
  others on that account.

## Tools

The tools come from the MCP server `agent-services`, which the plugin's session-start hook writes into
`~/.gemini/config/mcp_config.json` (on Windows `%USERPROFILE%\.gemini\config\mcp_config.json`). Other names for the
same server: `agent-services-sh` on a Mac or Linux machine set up by plugin 0.1.1 or 0.1.2 (renamed to
`agent-services` at a session start since 0.1.5), and `agent-services_agent-services` (the plugin-prefixed name) on
a Windows install from before 0.1.3. They work only while this computer is signed in; signed out, the server offers
only `status`, which answers with the sign-in command, and the tools work as soon as the user signs in.

Antigravity does not put MCP tools in the top-level tool list: it lists them under `<mcp_servers>` and they are called
with `call_mcp_tool` (server name and tool name). Never conclude that agent-services is not loaded from the top-level
tool list; look under `<mcp_servers>` first. On the first turn of the first session the server may not be loaded yet:
Antigravity reloads `mcp_config.json` after the hook writes it (about half a minute), so the tools usually appear on
the next turn, or in a new session. On a Mac, a red error on a server `agent-services_agent-services` saying
`"powershell" is not installed` comes from an install before 0.1.3 and is harmless while `agent-services-sh` or
`agent-services` works.

- `status`: whether the sign-in, the license and the company setting allow the service, and the methods choice.
- `lesson_lookup`: the methods for one work phase (plan, implement, test, review, deliver, checkpoint).
- `router_advice`: `advice` names the `invoke_subagent` `Model` for the task word, to use only when the user allows
  choosing models (plan, replan, acceptance: `pro`; review: `inherit`; default, explore: `flash`); otherwise keep
  `Model` at `inherit`. For a task name that starts with a known task word it also returns `brief_rule`, a short
  rule to copy into the subagent's brief.
- `checkpoint_advice`: whether now is a good moment to compact the conversation.
- `setup`: read only; `methods preview` shows the methods text, `info hooks` the hooks.
- `setup_methods`: changes the stored methods choice (`methods suggest`, `methods on`, `methods off`). Call it
  only with the user's own answer.

## When something fails

The hooks fail open: when the server cannot be reached or the sign-in is missing, Antigravity goes on unchanged.
Each hook waits at most 5 seconds. `DATA.md` in the plugin folder says exactly what is sent and kept.
