# agent-services for Antigravity

Working methods for the phase your work is in, a fitting model for each subagent, guards against leaked secrets and lost
files, task records that survive a compaction, and undo, in the Antigravity CLI (`agy`). It needs an agent-services account and
**Node.js 18 or newer** on your PATH ([nodejs.org](https://nodejs.org)). What it sends, keeps and stores: [DATA.md](DATA.md).
Licence: [LICENSE](LICENSE).

## Install

In a terminal, with git installed:

```
agy plugin install https://github.com/floating-thoughts/agent-plugin-agy/tree/v0.4.0
```

The end of the address fixes the install to this version.

1. Start `agy`. Where it asks you to review the plugin, open `/plugin`, read the list of hooks and allow them: the guards and
   backups are off until then.
2. Sign in, in a terminal window of your own. It asks for your email address, then for the code mailed to you:
   `node "$HOME/.gemini/config/plugins/agent-services/runtime/as.cjs" terminal login` (the same line in PowerShell and in sh).
   Never type the address or the code in the conversation: Antigravity keeps what you type there and sends it to the model.
3. Type `/agent-services status` in Antigravity.

`/agent-services` and a word is answered by the plugin itself, without the model; `/agent-services help` lists the words. You can
also ask in your own words. In an editor that runs `agy acp` the answer comes with a warning sign: Antigravity passes only that kind of line
on. The plugin's other lines for you, such as which model a subagent runs on, are not shown there.

**Status line.** In the first conversation the agent asks you once whether you want one below the prompt: the connection, running jobs,
savings, open questions and how much of your plan is used. `/agent-services statusline on` puts one command into your own
`~/.gemini/antigravity-cli/settings.json` (a copy of the file stays beside it), and Antigravity shows it from its next start.
`/agent-services statusline off` takes it out. A status line of your own is replaced only after you said yes, and comes back with `off`.
While it is on, the agent also tells you when a usage limit is near: Antigravity gives these figures to a status line and nowhere else.

**Savings page.** `/agent-services sharing page` writes your savings page as a file on this computer and opens it in your browser;
`/agent-services sharing page off` deletes it.

**Questions.** What only you may decide the agent asks you in its reply, with numbered answers. Type one of them, or `/agent-services`
and the number. The plugin takes the answer from your own message only.

If Antigravity says "agent-services is off", Node.js is missing, too old or not on the PATH: install it and restart Antigravity.

**What it cannot guard:** a worker of the `swarm` tool and a side question (`/btw`) run without hooks, so the plugin refuses the
first and does not see the second. Antigravity also runs a call when a hook does not finish in time ([DATA.md](DATA.md), section 4).

**How 0.3.0 was tested:** with Antigravity CLI 1.6.2 on Windows. It was not run on macOS or Linux, nor in the Antigravity desktop
app or IDE. 0.4.0 adds one short suggestion to each message you send (keep going until only things that need you are left), checked with automated tests.

## Update

The plugin tells you once when a new version is out, and says so when it fixes a security problem. You install it: close every
open Antigravity first (on Windows, 1.6.4 does not replace a plugin while it is open), then in a terminal; it replaces the old one:

```
agy plugin install https://github.com/floating-thoughts/agent-plugin-agy/tree/v0.4.0
```

`/agent-services update` looks for a new version and gives you the command with it. Start Antigravity again afterwards.
`/agent-services update auto on` lets the plugin run that command itself, at most once a day; it is off until you type it.
Where Antigravity does not replace a plugin while it is open, that cannot work: the plugin then tells you to do it yourself.

**From version 0.1.7 or older:** the plugin now runs on your computer instead of over a remote connection, so it needs Node.js and one
new sign-in (step 2 above). Its server comes with the plugin now. The old versions had written one, `agent-services`, into your own
`~/.gemini/config/mcp_config.json`; the new one takes that entry out by itself in the first conversation, when it is exactly what they
wrote, and leaves the rest of the file as it is. An entry you changed stays: delete it
yourself, because its script is gone.

## One seat

Antigravity, Claude Code, Codex and OpenCode on one computer share one seat; each keeps its own sign-in. A sign-in on another computer takes
the seat there.

## Remove

Type `/agent-services remove` and confirm: it signs out, takes the status line out and deletes `~/.agent-services/antigravity`. Then, in a terminal:

```
agy plugin uninstall agent-services
```

Copies of deleted files in `~/.agent-services/backups` and the `.agent` folders of your projects stay; delete them yourself
if you do not need them.
