# agent-services for Antigravity: what it sends, keeps and does

Type "/agent-services info data" (short) or "/agent-services info data full" (all of it) in Antigravity to see this note, "info hooks" to see
the hooks, and "info log" to see the request log on this computer: each request as sent, with the codes, tokens and your
sign-in address blanked, and its answer (the last few seconds can be missing).

## In short

- The plugin runs on your computer, in Node.js: one small server for each running Antigravity, one process for each
  conversation with its subagents, and a short one for each hook event. Antigravity gives it every prompt, tool call and
  tool result through its hooks; it reads them there.
- agent-services is a paid service and needs a sign-in. Signed out, the plugin sends nothing to it (except a sign-in
  you start). The guard against printed secrets, the backups before deletes, the override and undo then still work;
  everything else is off.
- Signed in, it sends small, fixed-format requests: counts, flags, ids, hashes, model names, the first word of a subagent's
  task and the names of common developer programs that commands run; never your prompts, code, file
  contents, paths or tool output. There are two exceptions: the owner's goal push (section 1) and, only after you joined
  your company's brain here, lessons, decisions and ledger entries. Those go encrypted: people of your company can read
  them, our service cannot (section 7). The service answers and then discards requests, apart from the records in
  sections 2 and 7.
- To protect the service, it logs access and usage (IP address, account id, device id, timestamps and usage events)
  to detect misuse, extraction of content and reverse engineering, and keeps that log for up to 24 months (section 2).
- Antigravity, Claude Code, Codex and OpenCode on one computer share one seat and one device id; each keeps its own sign-in.
- How the service makes its advice is a business secret; its answers come back in a fixed format (section 5), each
  copied into the request log here.

## 1. What is sent, and when

Every request goes to one fixed address built into the plugin, sealed end to end (X25519 and AES-256-GCM) inside the TLS
connection; every answer must carry the service's Ed25519 signature or it is not used. The network edge in front of the
service sees your IP address, the time and the size of each request, not its content. The plugin calls no other address,
except GitHub for the version check and your own MCP servers for the MCP server check (both below).
This note does not cover what Antigravity itself sends to its model, or keeps: the notes the plugin adds to a conversation become part of it.

**Every signed request** carries your account id, this computer's device id (`dev_` and 16 random hex digits), a time stamp,
a random nonce and a device signature.

**Signing in** (in a terminal): your email address; then the one-time code, a hash of a
new random token, the device's public key, the device id, the harness (`antigravity`) and the terms version you accepted. When many
sign-ins were started from your network or overall, a browser check comes first; its token is sent with your email address
again. The model sees neither the address nor the code, unless you type them in the chat: Antigravity keeps
what is typed there, also after /agent-services, and sends it to the model.

**Automatically, while signed in:**

| When | What is sent |
|---|---|
| Session start, and when the sign-in check is due | the plugin and contract versions |
| 7 days before sign-in expiry | a hash of the next token |
| Once per signed-in session | the update channel (stable or beta) and a support-address flag, to fetch the local engines' rule tables |
| Each subagent start (none at `routing off`) | the first word of its Prompt (at most 32 characters; the rest is never sent), its length, the subagent type, the requested model, the harness, the dispatch number, a hashed project id (an HMAC of the project folder with a key kept only here), a random per-session id, the main session's model id, whether your latest message asked for a review or, at `routing strict`, contains the word override (decided here; the message is never sent); the models and efforts you allowed; whether every plan step is checked done, and how often the same failure came back, as a flag and a count |
| After each turn of the main conversation | counters only: context use, turns, tool calls, finished plan steps, commits, minutes, the per-session id; except at methods level `off`, also that turn's non-zero counts (reads, searches, web calls, the longest read run, the largest result sizes, refused calls, repeats of one failure, subagents started, the longest call in seconds). No tool name, input, output, path or text |
| The first shell call with a given command, once per command and session (not at methods level `off`) | the per-session id and the program's name, only if it is on the plugin's public list of common developer commands |
| The first prompt of a session, after a compaction, and when the work phase changes | the per-session id, the role `antigravity`, the work phase, the version pinned and the channel, to fetch the working methods; the key of the toolbox index |
| A `toolbox` or `lesson_lookup` tool call | the per-session id, the pack key or phase and, for some, a topic or event name and the pack version |
| A file change, or a prompt, when these facts changed this session | about the project's `agent-state.md` only: whether it exists, says `phase: running` and has a goal, its number of plan steps, and the methods level; never its text or path |
| At most once each per session: when a session is resumed, when a plan starts or gets a new step, and when the work has a user interface | the per-session id, the role, the work phase and the event's name: `resume`, `module_start` or `ui` (noticed on this computer; no text, path or file name) |
| Session start, and once a day, only after you chose to upload | the daily usage summary (below), one per day not yet uploaded |
| When you change the upload choice, and once before an unconfirmed upload | your choice as a consent record: purpose `usage_upload`, yes or no |
| Goal push (owner only) | the session id (not on status); start adds the project path, goal and done criteria, acknowledgment the claim id, progress its text and evidence, stop its typed flag |

The **daily usage summary** holds: the day and the plugin version; per model, token counts and cost (models without a price in the
plugin's list carry no cost); per task type (a word from a fixed list), model and hashed project, a count; session counts; the savings
figures; the tokens the plugin itself added; and the day's time figures. It holds no prompt text, file contents, file paths
or session ids; "/agent-services sharing preview" shows one upload exactly.

**Only when you ask for it:** the weekly-email and company-email switches, and for a company admin `members`,
`members add` and `members remove` (the member's email address, after a question).

**Not our service:** once a day while somebody sits at a conversation, and when you ask for "/agent-services update", `git ls-remote` reads
the version tags of the plugin's public repository on GitHub; it sends nothing about you. The plugin names a newer version, and you
install it with `agy plugin install`, which contacts the same host. Only if you typed "/agent-services update auto on" (it is off
otherwise) does the plugin run that command itself, for each new version once and at most once a day; you are told each time, and
"/agent-services update auto off" ends it. The model has no tool for this switch: the plugin takes typed words only from Antigravity's own
report of them, and refuses commands that would imitate one. That has a limit: any program that runs as you could imitate the plugin's own
files, and a script written to hide what it does is not seen.
Mail (sign-in codes, weekly emails) goes through an email delivery service.

**Your own MCP servers:** about 20 seconds after a conversation with somebody at it starts, in the background and also while signed out,
the plugin reads the servers in `~/.gemini/config/mcp_config.json` and in the `mcp_config.json` of each installed plugin. It sends each
remote one that is on a MCP `initialize` request at its configured URL, with the headers you configured for it (at most 10 seconds), and
only looks whether the program of a local one exists. "/agent-services mcp check" does the same at once and starts each local one for at
most 5 seconds with one `initialize` request. Nothing of this goes to our service; header and environment values are masked in the texts.

## 2. What the service keeps, and for how long

| What | Kept | For how long |
|---|---|---|
| Request log: time, route, status, error code, account id, device id, a token hash prefix, keyed hashes of IP addresses, the rate limit hit (IP addresses taken out), whether the request was sealed, latency | yes | 90 days (at most about 20 MiB plus one older copy) |
| Mail log: time, kind of mail, the recipient's address masked, whether it was sent | yes | 90 days (about 5 MiB plus one older copy) |
| Your account: email, company, plan, status, role | yes | while the account exists; a deleted account is signed out at once and erased 7 days later (the access and usage log below runs out on its own schedule) |
| Account links (sha256 of an earlier account id merged into yours, time, reason) | yes | while the account exists |
| Each sign-in: device id and public key, harness (`antigravity`), a token check value, plugin version, times | yes | while active, then 30 days |
| Sign-in code | a check value and the code encrypted with a server key | until used or replaced by the next code request |
| Sign-in IP addresses and lockout counts | keyed hashes only | from 1 hour to 30 days after use, deleted at the next sign-in activity after that (lockouts: 24 hours after the last count) |
| Anti-abuse records: failed signed requests and lockouts, per IP address (not hashed) and per account | yes | about 10 to 15 minutes |
| Daily usage summaries | as sent, one set per computer (a keyed hash of its install id) | 395 days; dropped after an account uploads nothing for 30 days |
| Subagent, checkpoint and run-limit requests | not kept; one count per day, account, route and outcome | while the account exists |
| Goal push timer | project path, goal, criteria, schedule, state, latest progress and evidence, pending claim, a hash of the starting session id | one row per owner account until replaced or erased |
| Served content delivered (working methods, rule tables, toolbox packs, kits): part of the access and usage log | account id, per-session id, role, device id, phase or pack key, item versions and ids, when; no text from you | 24 months after the delivery, also after the account is deleted |
| Weekly-email setting and sends; your methods channel | yes | while the account exists |
| Consent records (weekly email, company summary, savings record, terms, privacy policy, business-use and 18+ declaration) | yes, with your account id, never your email | current answer while the account exists; older answers 3 years; after an erase kept under a random id |
| Audit log of administrative actions (random ids, no email or IP address), chained by hashes | yes | 3 years |
| Audit and alert records (sign-ins, sign-outs, rotations, setting changes, limits hit; a masked email at most; IP addresses and email hashes are taken out of alerts before they are stored) | yes | audit 13 months, alerts 90 days |
| Backups of the database (everything above except the logs) | encrypted daily copies on and off the server (once the operator has set up the backup key) | 14 days on it, about 30 days off it |

**Access and usage log.** To protect the service, we log access and usage: IP address (keyed hash; in clear only in
the anti-abuse records), account id, device id, timestamps and usage events (such as which served content was
delivered). It is the request log, the anti-abuse records and the served-content record above. We use it only to keep
the service secure, detect and investigate misuse (scraping, account sharing, bulk extraction of content,
circumventing limits or technical measures, reverse engineering) and enforce the terms. Each part is kept as its row
says, at most 24 months, also after an account is deleted. A person, never an automated decision, decides any
suspension for suspected misuse.

## 3. What a company admin sees about you

Your company's view is set by our operator: **totals only** (the company's weekly savings estimate, seats, settings,
and its totals of sessions, helper agent runs and AI usage at list prices; nothing per member) or **each member**
(also each member's email address, device count and weekly savings estimate, never ranked). The admin never sees
your token counts, costs, task types, project ids, times of use, IP addresses, prompts or code. The plugin tells you
which view applies and when it changes; the setup tool's `company view` shows your own row exactly as the admin's board does.

`/agent-services company` and `members` are for the company admin only (the company board, the email switch, the member list); anyone else gets one line saying so, after one sign-in check that asks the service for the role. The admin can add a member by email address within the paid seats and remove one (signed out everywhere; the account and its figures stay). The company can pause agent-services and set the savings record on or off for everyone; set on, nothing of yours is uploaded until you answer the upload question.

What you type after /agent-services the plugin answers itself, and no model is asked. The typed line stays in the conversation, though, and goes to
the model with your next message. When you ask in your own words instead, the model runs the command and reads its answer: the company
board and the member list (email addresses), the company brain's members and waiting devices with their safety codes, and the
ledger's status and check are then in the conversation, and go to the provider of the model like the rest of it. No part of a recovery key is
asked for in Antigravity.

## 4. What stays on this computer

None of this is sent, except as listed in sections 1 and 7.

| Where | What |
|---|---|
| `~/.agent-services/antigravity/store/` | the sign-in in plain text (token, next token during a rotation, device key; any program running as you can read it), account id and plan; after a wrong sign-in code, your email address and the time, until you are signed in; your choices and switches; the last copy of the two served reliability tables (deleted at sign-out); the key for the project hash; counters and cached savings figures; session ids and times; the last 20 sign-outs |
| `~/.agent-services/services/device.json` | this computer's device id, shared with the plugins of the other tools (not a sign-in on its own) |
| `~/.agent-services/antigravity/services/` | `outbox/<day>-<session>.jsonl`, the request log: each request as sent (codes, tokens and email addresses of a sign-in or a member blanked) and its answer, 90 days; small state files, among them per-day usage figures |
| `~/.agent-services/antigravity/methods.md` and its sibling files, and one marked line in `~/.gemini/GEMINI.md` that points to it | only at `methods on` |
| `~/.agent-services/antigravity/kits/<key>/<version>/` | the files of a toolbox pack, saved only when the model calls `toolbox` with `files` true, each checked against its SHA-256. The plugin never runs them |
| `~/.agent-services/backups/` | shared with the plugins of the other tools, also while signed out: a copy of what a shell command is about to delete or overwrite, with its path, time, size and file count in `index.json`. On another Windows drive the copy can go in `<drive>:/.agent-services-backups/`. Copies of unchanged git-tracked files expire after 5 days; other copies stay until removed with the undo tool. A path over 1 GB, and a copy that is not finished in about 8 seconds, makes the plugin refuse the command once; sent again unchanged within ten minutes, it runs without a copy. Only an overwrite of 1 MB or less runs at once, with a note that no copy was made |
| `.agent/` in a project | the plugin's records: tasks, background jobs, test runs, refusals (hashed, without the command), `handover.md` (rewritten at every turn end and before a compaction), `lessons.md`, `pending.md`, reports and delivery drafts |
| `agent-state.md` and the decisions file in a project | the plan and the decisions, read; written only by the `task_state` tool |
| `refs/agent-services/snap/<id>` in a project's git repository | snapshots of the working tree, labelled by the prompt's first 60 characters with secrets masked; the newest 50 are kept; a normal push does not send them |
| `~/.agent-services/antigravity/run/` | where the hooks find the plugin's server: for each running Antigravity a file with the name of a local pipe (Windows) or socket and a random secret, readable by your user, and a note for each open conversation. When the path of your home is too long for a socket, that one is in a private `as-` folder in the temporary folder. No network. What is left over goes at the next start |
| `~/.gemini/antigravity-cli/settings.json` | your own file. Only after your yes, "/agent-services statusline on" puts one entry, `statusLine`, into it; "statusline off" and "remove" take exactly that out, and put back the one it replaced. `settings.json.bak-agent-services` is the file as it was before the last change |
| `~/.agent-services/antigravity/line/` | only while the status line is on. Antigravity runs `statusline.cjs` with its state as JSON (your email address, folder, model, context and quota among it). Kept of that: the share used and the reset time of each quota, and the size of the context window. The plugin writes there what the line shows of a conversation: connection, jobs, number of open questions, savings. Files of conversations go after 3 days; nothing is sent |
| `~/.agent-services/antigravity/savings.html` | the savings page: savings, counts, plan and service state, no text of your work. Written and opened only when you ask (`/agent-services sharing page`); it loads nothing from the network. Writing it can fetch your current savings figures from the service. `/agent-services sharing page off` or `remove` deletes it |
| a named pipe, or a socket in the temporary folder, named after the conversation id | shows that the conversation is open, and gives a waiting message of the plugin (below) to who connects; no network |
| `~/.gemini/config/mcp_config.json` | your own file. Versions up to 0.1.7 added a server `agent-services` (on macOS and Linux also `agent-services-sh`) to it. This version takes that entry out once, only when it is exactly what they wrote, and changes nothing else in the file. `mcp_config.json.bak-agent-services`, their copy of the file from before the entry, stays |

The working methods, the rule tables and the toolbox index are held in memory for the session and reach the model as hook
context; Antigravity then keeps them in its own record of the conversation like every other message. A file with them is written only at
`methods on`.

The plugin also reads Antigravity's records of conversations (`~/.gemini/antigravity-cli/brain`): this conversation's for how calls and turns
ended, for the context use, for your latest message and, after a compaction, for your own earlier ones; those of ended subagents and of past
days for token counts. While signed in it looks for passwords and keys: one in your prompt cannot be hidden from the model in Antigravity, so the model
is told, once for each secret, to ask you to replace it or to accept the risk; one in the result of a tool is masked before the model reads it (one exception below).

**What the plugin cannot guard in Antigravity:**

- Antigravity runs a tool call when a hook crashes or takes longer than its limit (15 seconds). The plugin refuses the call by itself before that
  time is over, but a computer so busy that the hook does not get to run is a gap.
- Without Node.js 18 or newer no hook runs: no guard, no backup. The first message of a conversation then says so.
- A worker of Antigravity's `swarm` tool runs without hooks, so the plugin refuses to let the model add one. A side question (`/btw`) runs none either.
- When a command goes on in the background, Antigravity hands the model what it has printed so far without asking a hook: a secret in that part is
  not masked. What it prints later is.
- When the plugin's server does not answer, calls that run or write something are still checked for printed secrets, dangerous commands,
  commands that speak in your place, and the locks that stand in the project (`.agent/test-lock.json`, the requirements file). Lost until it
  is back: the backups, the locks kept only in memory (who wrote which test, which subagent works on which file) and an override you typed.
- What you type is known from Antigravity itself, not from its record of the conversation (`.system_generated`). The plugin refuses commands
  that name its own hook programs, its `run` folder, or that may write into that record; reading the record stays allowed. A script file, or
  words put together while it runs, is not seen. A row written there anyway is no command and no override, but it can show up among your
  earlier messages, which the model gets again after a compaction, and in the usage figures. `agy plugin disable` is not refused by the
  plugin: whether it runs is up to Antigravity's own permission question.

**Turns it starts:** the plugin can start a turn of an idle conversation only while a command of its own waits there, `wait.cjs`, which only listens. It
asks the model to start it when a goal push runs, or when background work goes on that it looks after, and somebody sits at the
conversation. For a wait of more than 3 hours it asks the model to set a timer of Antigravity's own (`schedule`) instead, which ends with Antigravity. Its message ends that command, and Antigravity then starts the turn; this uses your quota. It never writes to another
conversation, it never approves a call for you, and it does not compact a conversation: it shows you a `/compact` line to type.

**Your sign-in is stored unencrypted.** Anyone using your account on this computer, and any software under it, can read the
token and device key, and a copy works as your sign-in until the token is replaced or you sign out. "/agent-services logout"
ends the sign-in on the service and deletes the token; do that on a shared or retired computer.

Plugin versions up to 0.1.7 kept a sign-in of their own in `%LOCALAPPDATA%\agent-services\antigravity\` (Windows) or
`~/.local/state/agent-services/antigravity/` (macOS, Linux). This version neither reads nor deletes it; you can delete that folder. That
sign-in ends after 30 days unused, or at once when you sign in with this version and your account has no seat left.

## 5. What comes back

Each answer has a fixed shape: the sign-in check (accepted, plan, routes, your company's settings and view);
subagent routing (route, pass or deny, model, reason code, hint, short rules, a routing line and, when
asked, the routing table as text); checkpoint timing and turn advice (short lines labelled
`agent-services suggestion`); run limits for a command head; the planning-gate verdict; the working methods and
just-in-time items (text, each checked against its SHA-256 and cleaned of invisible characters); toolbox packs;
savings, report and activity figures; the company summary for admins; the rule tables with the support address (only
for a signed-in account with an active license; held in memory, shown by "/agent-services help"); and switches.
Served content (methods, rule tables, toolbox packs and kits) carries a copyright notice (Copyright Yi Zhang, all rights
reserved), is confidential and is licensed for internal use only under the terms. The request log keeps each item's id and
SHA-256 but not its text.

## 6. What you can turn off

Type these words in Antigravity, or ask for them in your own words; what only you may decide the model asks you in its reply, and only your own typed answer counts.

| To stop | Type |
|---|---|
| everything sent to the service, and every engine that needs the served tables | "/agent-services logout" |
| the upload of the daily usage summary and the weekly email | "/agent-services sharing off" (the email alone: "sharing mail off") |
| the working methods, the turn advice and the planning gate | "/agent-services methods off" |
| subagent routing | "/agent-services routing off" (back: "routing suggest", the default, or "routing strict") |
| the status line and the usage figures it brings | "/agent-services statusline off" |
| automatic methods approval | "/agent-services methods auto off" (off by default) |
| all hooks, the guards and backups included | switch the plugin off in `/plugin`, or run `agy plugin disable agent-services` |
| everything on this computer | "/agent-services remove", then `agy plugin uninstall agent-services` in a terminal |

"/agent-services remove" signs out, takes its line out of `GEMINI.md` and its status line out of Antigravity's settings, and deletes `~/.agent-services/antigravity`. It leaves the device
id and the backups, which the plugins of the other tools share, your projects' `.agent` folders and git snapshots, and what the
service keeps for your account. `agy plugin uninstall` deletes the plugin's own folder and nothing else.

## 7. The company brain, the ledger and company kits

Off until your company set them up and you joined with "brain setup" on this computer. Setting one up is not
possible in Antigravity: that is done in Claude Code or in the browser. They stop after "brain leave" or
"logout". All texts below are encrypted on this computer before they are sent. Our service holds no key that opens them.

**What goes to your company, and who can read it**

| What | When | Who can read it |
|---|---|---|
| A lesson recorded with grade E2 or E3: its text, grade, time and a keyed hash of the project folder | when it is recorded, at most 20 a day together with decisions | admins and curators of the company brain |
| A decision recorded with `share`: the same, without a grade | the same | the same |
| Ledger entries: every decision; each side effect recorded (key, kind, state, request); each delivery (summary, file paths); each refusal by the plugin's rules (rule, tool, a hash of the input, never the command); changes of the member list; session and subagent ids and times | at the end of a turn, and after 50 entries or 15 minutes | the company's admins and auditors |
| A published version of the brain | when an admin runs "brain publish" | every member of that brain |

Your own entries stay open to you, and the person with the recovery sheet of your company can open them. The admin's
view described in section 3 comes on top of that. Secrets in a known format are hidden in every one of them. Lessons and
shared decisions also lose phone numbers and email addresses, local IP addresses, paths in your home folder and the terms your company
listed; an entry where one is still found afterwards is not sent.

**What our service sees:** your company's id, account and device ids, public keys and roles, random ids, the kind, version,
rounded size and time of each encrypted object, checkpoint hashes and entry numbers, and your IP address as for every
request. With "brain storage own" the encrypted objects go to your company's folder instead, and the ledger gets no
receipts from the service.

**How long it keeps them:** ledger entries, lessons, checkpoints and their receipts 395 days, the newest 10 versions of the
brain (your company can change both), a device that waits for approval 14 days, the member list and the encrypted keys while
your company uses the brain. When your account is erased, your ledger entries stay with the company; your inbox items go.

**Company kits**, only if your company bought one: know-how that our operator writes for your company, so the operator knows its
text. It is sealed to your company's admins; "kit accept" puts it into the company brain, where every member can read it. The
service is told that a kit version was accepted or exported, with a hash. A kit not accepted within 30 days is deleted. For 30
days after your company's license ends, an admin can still write the brain and the kits as plain files with "kit export".

**What stays on this computer**

| Where | What |
|---|---|
| `~/.agent-services/antigravity/sealed/` | your key to the brain and ledger, separate from the ones of the other tools. Windows (DPAPI) or the macOS Keychain protects it for your user. Linux has no key store the plugin can use: the file is plain, in a folder closed to other users. A program running as you can use the key on every system. "brain leave" keeps it; "remove" deletes it |
| `.agent/ledger/` in a project | the ledger entries as plain text |
| `~/.agent-services/antigravity/brain-work/` | for an admin or curator: the lessons that wait, opened, and the review files, as plain text |
| your Documents folder | ledger exports, plain text |

The brain itself is opened in memory. The model sees a company pack when it opens one, and Antigravity keeps that in its record of the conversation.
