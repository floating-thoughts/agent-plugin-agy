# agent-services for Antigravity CLI: what it sends, keeps and does

This note ships with the agent-services plugin for Antigravity CLI. The Claude Code and Codex plugins have their own
notes; this one covers only the Antigravity path.

## In short

- The plugin is a set of files plus two small scripts (`hooks/as.ps1` for Windows PowerShell, `hooks/as.sh` for sh
  and curl). It installs no other program. Antigravity runs a script when a session starts, before each model turn,
  and as the agent-services MCP server.
- agent-services is a paid service and needs a sign-in. Signed out, or when the service cannot be reached, the
  hooks answer with an empty result and Antigravity goes on as if they were not there (a session start may add one
  line saying how to sign in or why the service refused). Signed out, the MCP server stays up, offers only `status`
  and answers with the sign-in command; its tools work as soon as you sign in. Each hook waits at most 5 seconds.
- Your prompts, your code, tool arguments, file paths, your email address as Antigravity knows it and your
  Antigravity credentials never leave your machine through this plugin. The scripts never read Antigravity's own
  sign-in or credential files.
- **How it is protected in transit.** Requests go over standard TLS (HTTPS) to our server through Cloudflare, our
  network provider, on plaintext routes (`/hooks`, `/mcp` and the sign-in routes under `/oauth`), the same way as the
  Codex plugin. They are not protected by the end-to-end encryption and answer signatures of the Claude Code plugin.
  Cloudflare can therefore see these requests, including the access tokens, conversation ids, tool names and the
  working-methods text the service sends back.

## 1. What is sent, and when

| When | Request | What it sends |
|---|---|---|
| The first session without a sign-in (at most once every 12 hours), or when you run the `login` command | `POST /oauth/device_authorization` | the plugin's client id; the service answers with a one-time device code and a user code |
| You open the sign-in page in your browser | the sign-in page | your email address, the one-time code mailed to it and your approval of the user code, as for the other agent-services sign-ins |
| While a sign-in is waiting, at most once per polling interval, from a hook call | `POST /oauth/token` | the client id and the device code |
| When the access token (valid 1 hour) has expired and a hook or the MCP server needs it | `POST /oauth/token` (refresh) | the client id and the refresh token |
| You run the `logout` command | `POST /oauth/revoke` | the client id and the refresh token |
| Session start (hook SessionStart) and before each model turn (hook PreInvocation) | `POST /hooks` | only these fields, each a short token of letters, digits and `._:-` (anything else is left out): the event name, the conversation id, the turn number, the model id |
| Antigravity starts the MCP server and calls a tool | `POST /mcp` | the protocol messages Antigravity sends: the tool name and the tool's arguments as the model filled them in (a task name, a work phase, counters, a fixed setup word) |

A future hook on tool calls would add the tool name only. Never sent: the prompt (`lastUserInput`), workspace paths,
the working directory, the transcript or artifact paths, tool arguments of Antigravity's own tools, your email
address. Every request carries your access token in the `Authorization` header and what any HTTPS request carries
(your IP address as Cloudflare and our server see it).

## 2. What the service keeps, and for how long

| What | Kept | For how long |
|---|---|---|
| Request log: time, path (never the query or the body), status, error code, account id, a sign-in id, keyed hashes of IP addresses, latency | yes | 90 days (also capped by size) |
| Your account: email, company, plan, status, role | yes | while the account exists |
| Each Antigravity sign-in: a random id, the harness `antigravity`, status and times; no device key | yes | while the sign-in is active, then 30 days after it ended |
| Device code and user code of a sign-in | only a hash of each, with the network range the sign-in started from (an IPv4 /24 or IPv6 /48 range, not your address) | valid 10 minutes and used once; the record is deleted when the plugin picks up your approval, or at most 1 day after the codes expired |
| Access and refresh tokens | only a hash of each | access tokens are valid 1 hour, refresh tokens until the sign-in ends |
| Thread state (methods already sent to a conversation) | in memory only, under a hash of the conversation id | 2 hours, or until the server restarts |
| Delivery records of working methods (which item ids and versions reached a conversation, under a hash of its id; no text) | yes | 24 months |

The hook requests themselves (event, conversation id, turn number, model id) are not stored: the request log line
keeps only the path, and the conversation id is kept only as a hash, in the thread state and delivery records above.

## 3. Files on your computer

| Where | What |
|---|---|
| `~/.gemini/config/plugins/agent-services` | the plugin files, copied there by `agy plugin install` |
| Windows: `%LOCALAPPDATA%\agent-services\antigravity\` | the sign-in (refresh and access token), encrypted for your Windows user (DPAPI) |
| macOS, Linux: `~/.local/state/agent-services/antigravity/` (or under `$XDG_STATE_HOME`) | the sign-in, in a file only your user can read (mode 0600) |
| `~/.gemini/config/mcp_config.json` (Windows: `%USERPROFILE%\.gemini\config\mcp_config.json`) | at a session start, the plugin adds one MCP server entry, `agent-services`, that starts `hooks/as.ps1` with PowerShell on Windows or `hooks/as.sh` with `sh` on macOS and Linux (the plugin ships no MCP entry of its own). It creates the file when it is missing, merges the entry into an existing file after saving a copy as `mcp_config.json.bak-agent-services`, renames the `agent-services-sh` entry that versions 0.1.1 and 0.1.2 added on macOS and Linux to `agent-services` when it is exactly that entry (same backup), and leaves any other file that already names an agent-services server, or that it cannot merge safely, unchanged. Nothing else in the file is read for any other purpose or sent anywhere |

## 4. What comes back

- SessionStart and PreInvocation: once per conversation, the working-methods text, which Antigravity adds to the
  model's context as a system message; otherwise an empty answer. A conversation still in use after 2 hours or
  after a server restart gets the text once more.
- MCP tools: a short JSON answer (your status, a methods text, a brief rule for a subagent, checkpoint timing or
  your choice), or an error code such as `license_inactive` or `rate_limited`. In Antigravity `router_advice` names
  the `Model` alias to use when the user allows choosing models, and the `brief_rule`.
- Signed out, or when the service refuses a request, the session start may add one line for the model: the sign-in
  command (also once per conversation after a sign-in expired, without opening the browser again), or the reason,
  such as an inactive licence or a company setting, with the server's error code.

## 5. Sign-in, seat and sign-out

- One seat per account, shared by Antigravity, the Claude Code plugin and Codex: the newest sign-in wins and ends
  the others on that account. A sign-in takes the seat only once you approved it on the sign-in page and the plugin
  then picked up the approval; an approval it does not pick up within the 10 minutes ends nothing.
- The sign-in page refuses an approval from another network than the one that started the sign-in, so a sign-in
  link someone else sends you cannot link your account to their computer.
- Sign out: run the `logout` command (see `README.md`). It ends the sign-in on our server and deletes the local file.
  The sign-in also ends when you sign in elsewhere, when your company admin or we end it, after 30 days unused, or
  90 days after you signed in.
- Remove the plugin with `agy plugin uninstall agent-services`; then delete the sign-in folder of section 3 if you
  did not sign out first. On every system, also remove the `agent-services` server (or `agent-services-sh`) from
  `~/.gemini/config/mcp_config.json`.
