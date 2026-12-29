// The entry point that the app starts for `npm`, so that node_modules/npm can stay unmodified.

const readline = require('node:readline')

// The output goes to the terminal of the app, but through a pipe. These are the parts of a
// terminal stream that npm uses, for example to show its progress.
for (const stream of [process.stdout, process.stderr]) {
  stream.isTTY = true
  stream.cursorTo = (...args) => readline.cursorTo(stream, ...args)
  stream.clearLine = (...args) => readline.clearLine(stream, ...args)
}

// npm runs inside the app extension: exiting would end that process before it has delivered the
// output and the exit code. Node ends on its own once npm has nothing left to do.
process.exit = (code) => {
  if (code !== undefined) process.exitCode = code
}

// npm is part of the app and can't be updated on its own.
process.env.npm_config_update_notifier ??= 'false'

require('./node_modules/npm/lib/cli.js')(process)
