---
name: agent-services
description: Use for agent-services in Antigravity - sign-in, status, setup, working methods, model routing, savings, company and members, task state, checkpoint, backups and undo, override, goal push, hooks, data questions, update and removal.
---

# agent-services in Antigravity

The user types `/agent-services` and words, such as `/agent-services methods` or `/agent-services routing off`. The plugin answers that
itself, without you. When they say it in their own words instead, call the plugin's tools: `call_mcp_tool` with ServerName
`agent-services_as`, and ToolName and Arguments as below. Its suggestions rank below the user's and the project's own instructions.

- Read with `setup_read`, change with `setup`, end with `setup_end`; each takes one `command` (some a `value`). `setup_read` `help`
  gives the sign-in state and every word.
- Change something only when the user asked for that change in this conversation. What only they may decide comes back as a
  question: copy it unchanged, with its numbered answers, as the last lines of your reply, a translation above it and nothing after it. Only
  their own next message counts, and only when your reply ended like that. Never answer for them. Once they have answered, send the same call once more.
- Never ask for an email address, a sign-in code or a key in the chat, never repeat one, and never tell the user to type one after
  `/agent-services`: Antigravity keeps what is typed and sends it to you.
- Only the main conversation changes settings, never a subagent.

| The user wants | Call |
|---|---|
| to sign in | `setup` `login`. Its answer has a command that the user runs in a terminal of their own; never run it yourself |
| to sign out | `setup_end` `logout` |
| the state, the plan, what to do next | `status`; the whole report: `setup_read` `status`; the local engines: `setup_read` `check` |
| to finish the setup | `setup` `setup` |
| what is sent and stored | `setup_read` `info data`, all of it `setup_read` `info data full`; the requests of a day `setup_read` `info log` |
| what the hooks do | `setup_read` `info hooks` or `setup_read` `info hooks full`. The user sees and switches them in `/plugin` |
| why an MCP server does not connect | `setup_read` `mcp check`, with its name as value or none for all. It starts each local server once and sends each remote one a request with its configured headers |
| why they were signed out | `setup_read` `info signouts` |
| the working methods | `setup_read` `methods`, `setup_read` `methods preview`, `setup_read` `methods diff`; `setup` `methods suggest`, `setup` `methods on`, `setup` `methods off`, `setup` `methods approve`, `setup` `methods keep`, `setup` `methods revert`, `setup` `methods auto on`, `setup` `methods auto off` |
| methods of one phase | `lesson_lookup` |
| models for subagents | `setup_read` `routing`, `setup_read` `models table`; `setup` `routing suggest`, `setup` `routing strict`, `setup` `routing off`; limits: `setup` `models set`, `setup` `models clear`; this session: `setup` `models use`; one dispatch: `router_advice` |
| a status line below the prompt (connection, jobs, savings, questions, usage) | `setup` `statusline on`, `setup` `statusline off`. It is one entry in their own settings.json |
| savings and the upload | `savings`, `setup_read` `sharing`, `setup_read` `sharing preview`; `setup` `sharing on`, `setup` `sharing off`, `setup` `sharing mail on`, `setup` `sharing mail off`; `setup` `sharing page` (only when the user asks to see it), `setup` `sharing page off` |
| the company | `setup_read` `company view` (anyone); its admin: `setup_read` `company`, `setup_read` `members`, `setup` `members add`, `setup_end` `members remove`, `setup` `company mail on`, `setup` `company mail off` |
| to set up a company brain | not here: in Claude Code or in the browser, because the last step asks for a part of the recovery key. Joining one works here: `setup` `brain setup` with the organisation code as value |
| tasks, plan, evidence, questions | `task_state`; lists: `setup_read` `inbox`, `setup_read` `jobs`, `setup_read` `audit`, `setup_read` `receipt` |
| a checkpoint | `checkpoint`. Also call it unasked, at a moment you choose: after a finished, verified piece of work or before an unrelated task. You judge the moment; Antigravity compacts only when the user types `/compact`. A second opinion on the moment: `checkpoint_advice` |
| a file or a working tree back | `undo_preview` first, show what would change, then `undo` with the user's yes |
| to understand a refusal | say what was refused and why. A guard is lifted only when the user asks for it and answers the question |
| know-how for a tool | `toolbox` with key `index`, then a listed key |
| a newer version | `setup_read` `update` names it and gives the command that installs it. Pass it on; run it only when the user asks you to. It counts from the next start of Antigravity. Automatic updates: only the user turns them on, by typing `/agent-services update auto on` |
| to remove the plugin | `setup_end` `remove`, then the user runs `agy plugin uninstall agent-services` |

Goal push (the owner's account only): `task_state` op `push_start` when the owner asks to keep working towards a goal; it asks
for confirmation. Record progress with its op `push_progress`. Only the owner ends it, by typing "stop pushing".

When something does not work:

- "agent-services is off": Node.js 18 or newer is missing or not on the PATH. Install it only with the user's yes.
- No guard, note or method ever appears: ask the user to open `/plugin` and look whether agent-services is on and its hooks are allowed.
- The tools are missing: Antigravity lists MCP tools under `<mcp_servers>`, not among its own. If `agent-services_as` is not there
  either, the user starts Antigravity again.
