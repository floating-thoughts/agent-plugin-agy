// Waits for the next message of agent-services for one conversation, prints it and ends: node wait.cjs <conversation>. The agent leaves this
// running as a daemon, because Antigravity starts a turn of an idle conversation when such a command ends (thread.ts). It only listens.
const { connect } = require('node:net')
const { tmpdir } = require('node:os')
const { join } = require('node:path')

const conversation = process.argv[2]
const socket = connect(process.platform === 'win32' ? `\\\\.\\pipe\\agent-services-${conversation}` : join(tmpdir(), `as-${conversation}.sock`), () => socket.write('wait\n')) // as host/instance.ts socketOf
socket.on('error', () => undefined).pipe(process.stdout)
