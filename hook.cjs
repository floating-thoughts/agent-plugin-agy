// One hook event of Antigravity: the payload from stdin goes to the plugin's server (runtime/as.cjs mcp, router.ts), its answer to
// stdout. Without a server a call that runs or writes something is checked here, by the guards that need nothing else.
if (parseInt(process.versions.node) < 18) process.exit(1) // hooks.json then says that the plugin is off
const fs = require('node:fs')
const { connect } = require('node:net')
const { homedir } = require('node:os')
const { join } = require('node:path')
const { execFileSync } = require('node:child_process')

const EVENT = process.argv[2]
const ANSWER_MS = EVENT === 'SessionStart' ? 18000 : 8000 // hooks.json gives 20 s and 15 s; agy runs the call when a hook takes longer
const GUARD_MS = 12500
const RUN = join(homedir(), '.agent-services/antigravity/run') // as router.ts has it
const NO_ACTION = /^(?:read_file|update_steps|search_web|list_resources|read_resource|ask_\w+)$/ // neither runs nor writes anything
const UNCHECKED = { decision: 'deny', reason: 'agent-services note: the safety check could not run, so this call was not run. The same call may pass when it is sent again; otherwise tell the user to restart Antigravity.' }
const NO_SERVER = 'agent-services runs without its server: guards only. Antigravity starts it again with your next message; if the tools of agent-services are missing then too, restart agy.'
const NOTICE = { injectSteps: [{ systemMessage: { systemMessage: `${NO_SERVER} Tell the user so in one line.`, metadata: { user_markdown: NO_SERVER } } }] }

// A server makes RUN before agy runs the first hook, however slowly it starts. Without RUN the user removed the plugin's folder, or no
// server ever started: nothing here tells which, so the text holds for both. The guards alone go on.
const GONE = 'agent-services is not running here: its folder on this computer is missing.\n' +
  'If you removed it: to take the plugin out of Antigravity too, run in a terminal: agy plugin uninstall agent-services\n' +
  'If you did not: start agy again. If this line then comes back, its server cannot start: look whether "node --version" in a terminal says 18 or newer, and whether something blocks Node.js.'
function noFolder(raw) {
  if (EVENT === 'SessionStart') return { injectSteps: [{ systemMessage: { systemMessage: `${GONE}\nTell the user so, in short.`, metadata: { user_markdown: GONE } } }] } // agy's terminal shows no user_markdown
  const isTyped = EVENT === 'PreInvocation' && raw.invocationNum === 0 && /^\s*\/agent-services\b/.test(raw.lastUserInput)
  return isTyped ? { injectSteps: [{ errorMessage: { userMessage: GONE } }], terminationBehavior: 'terminate' } : {} // no model is asked
}

const read = (name) => { try { return JSON.parse(fs.readFileSync(join(RUN, name), 'utf8')) } catch { return null } }
const alive = (pid) => { try { process.kill(pid, 0); return true } catch (error) { return error.code === 'EPERM' } }
const serverOf = (agy) => { const s = agy && read(`${agy}.json`); return s && alive(s.pid) ? s : null }

const done = (answer) => process.stdout.write(typeof answer === 'string' ? answer : JSON.stringify(answer), () => process.exit(0))

/** The parent of this process's parent: agy, when a shell runs the hook. */
function grandparent() {
  const [program, ...args] = process.platform === 'win32'
    ? [`${process.env.SystemRoot}\\System32\\WindowsPowerShell\\v1.0\\powershell.exe`, '-NoProfile', '-NonInteractive', '-Command', `(Get-CimInstance Win32_Process -Filter 'ProcessId=${process.ppid}').ParentProcessId`]
    : ['/bin/ps', '-o', 'ppid=', '-p', String(process.ppid)]
  try { return Number(execFileSync(program, args, { encoding: 'utf8', timeout: 5000, windowsHide: true, stdio: ['ignore', 'pipe', 'ignore'] })) } catch { return 0 }
}

/** The server of this conversation. The file c-<root> names the agy process that has it, so the search below runs once. */
function find(note) {
  const known = read(note)
  const own = serverOf(known?.agy)
  if (own) return own
  const agyLives = known?.agy && alive(known.agy)
  if (agyLives && known.lost) return null
  const all = fs.existsSync(RUN) ? fs.readdirSync(RUN).filter((n) => /^\d+\.json$/.test(n)).map((n) => serverOf(parseInt(n))).filter(Boolean) : []
  if (!all.length) return null
  // One server alone is this conversation's, unless the agy it was in still runs: that one lost its server.
  const agy = all.length === 1 && !agyLives ? all[0].agy : serverOf(process.ppid) ? process.ppid : grandparent()
  const server = serverOf(agy)
  fs.writeFileSync(join(RUN, note), JSON.stringify(server ? { agy } : { ...known, agy, lost: true }), { mode: 0o600 })
  return server
}

/** The server's answer; null when it is not there, undefined when it gave none. */
const ask = (server, raw) => new Promise((give) => {
  let text = ''
  let reached = false
  const socket = connect(server.pipe, () => { reached = true; socket.write(`${JSON.stringify({ secret: server.secret, raw })}\n`) })
  socket.setEncoding('utf8').on('data', (part) => { text += part }).on('end', () => give(text || undefined))
  socket.on('error', () => undefined).on('close', () => give(reached ? undefined : null))
  setTimeout(() => give(undefined), ANSWER_MS)
})

/** Whether the user was not told yet that the server is gone; where nothing can be kept, once per turn. */
function untold(note, raw) {
  const known = read(note)
  if (known?.told) return false
  try { fs.writeFileSync(join(RUN, note), JSON.stringify({ ...known, told: true }), { mode: 0o600 }) } catch { return raw.invocationNum === 0 }
  return true
}

async function main() {
  const raw = JSON.parse(fs.readFileSync(0, 'utf8'))
  const note = `c-${raw.rootConversationId}`
  const server = find(note)
  const answer = server ? await ask(server, raw) : null
  if (answer) return done(answer)
  if (EVENT === 'PreToolUse' && !NO_ACTION.test(raw.toolCall.name)) {
    setTimeout(() => done(UNCHECKED), GUARD_MS - performance.now())
    return done(await (await require('./runtime/as.cjs').load()).guard(raw))
  }
  if (!fs.existsSync(RUN)) return done(noFolder(raw))
  done(EVENT === 'PreInvocation' && answer === null && untold(note, raw) ? NOTICE : {})
}
main().catch(() => done(EVENT === 'PreToolUse' ? UNCHECKED : {}))
