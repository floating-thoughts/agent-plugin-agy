// The status line of agent-services in Antigravity's terminal, once the user turned it on ("/agent-services statusline on", line.ts): agy
// runs this whenever its state changes, gives it that state as JSON, and shows the one or two lines it prints. It keeps the newest figures
// of the plan and of the context for the plugin, and nothing else of the state (which holds the user's email address, for one).
const fs = require('node:fs')
const { homedir } = require('node:os')
const { join } = require('node:path')

const DIR = join(homedir(), '.agent-services/antigravity/line') // there while the status line is on (line.ts)
const FRESH_MS = 5 * 60_000 // the plugin writes its part at least every minute while the conversation is open
const NAMES = { seven_day: 'week', five_hour: '5 hours' }

const read = (name) => { try { return JSON.parse(fs.readFileSync(join(DIR, name), 'utf8')) } catch { return undefined } }

function write(name, value) {
  const path = join(DIR, name)
  const text = JSON.stringify(value)
  const tmp = `${path}.${process.pid}`
  try {
    if (fs.readFileSync(path, 'utf8') === text) return
  } catch { /* the first one */ }
  try {
    fs.writeFileSync(tmp, text, { mode: 0o600 })
    fs.renameSync(tmp, path)
  } catch { fs.rmSync(tmp, { force: true }) } // the status line is off, or somebody reads the file: the next run writes it
}

/** agy's quota buckets as Claude Code's rate limits. Only what agy says: a bucket without a share that is left is no figure. */
const limitsOf = (quota) => Object.entries(quota ?? {}).flatMap(([bucket, q]) => q?.disabled || typeof q?.remaining_fraction !== 'number' ? [] : [{
  bucket, kind: /week/i.test(bucket) ? 'seven_day' : /5.?h|five/i.test(bucket) ? 'five_hour' : bucket,
  percentUsed: Math.round((1 - q.remaining_fraction) * 1000) / 10, resetsAt: q.reset_time ?? null,
}])

/** Those that count for a model now: Gemini has buckets of its own, and a reading ends with its window. */
function limitsFor(limits, model) {
  const live = limits.filter((l) => !(Date.parse(l.resetsAt) <= Date.now()))
  const its = live.filter((l) => /gemini/i.test(l.bucket) === /gemini/i.test(model ?? ''))
  return its.length ? its : live
}

/** `state`: agy's JSON; `own`: what the plugin wrote for this conversation (line.ts). */
function lines(state, own) {
  const { context_window: context, model, terminal_width: width } = state
  const usage = limitsFor(limitsOf(state.quota), model?.id).map((l) => `${NAMES[l.kind] ?? l.kind}: ${Math.round(l.percentUsed)}% used`)
  if (context?.current_usage) usage.push(`context: ${Math.round(context.used_percentage)}%`)
  const cut = (text) => width > 10 && text.length > width ? `${text.slice(0, width - 1)}…` : text
  return [[own?.connection ?? 'agent-services', own?.jobs, own?.questions], [own?.saved, ...usage]]
    .map((parts) => parts.filter(Boolean).join(' · ')).filter(Boolean).map(cut)
}

function main(text) {
  const state = JSON.parse(text)
  const id = /^[\w-]+$/.test(state.conversation_id ?? '') ? state.conversation_id : undefined
  const limits = limitsOf(state.quota)
  if (limits.length) write('limits.json', limits)
  const { context_window: context } = state
  if (id && context?.current_usage) write(`${id}.context.json`, { used: context.used_percentage, window: context.context_window_size })
  const own = id && read(`${id}.json`)
  console.log(lines(state, own?.at > Date.now() - FRESH_MS ? own : undefined).join('\n'))
}

module.exports = { limitsFor, lines }
if (require.main === module) {
  let text = ''
  process.stdin.setEncoding('utf8').on('data', (part) => { text += part }).on('end', () => {
    try { main(text) } catch { console.log('agent-services') } // never an error: agy counts failed runs and then warns
  })
}
