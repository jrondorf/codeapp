// The entry point that the app starts for `npm`, so that node_modules/npm can stay unmodified.

const { readFileSync } = require('node:fs')
const Module = require('node:module')
const { join } = require('node:path')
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

// iOS does not let apps start other processes, so npm can't run the scripts of packages. Installing
// goes on without them, because most packages work anyway. This only replaces the script runner of
// the code that installs: `npm publish` must still fail if it can't build the package.
const { log } = require('./node_modules/npm/node_modules/proc-log')

const skipScript = async ({ event, path, pkg }) => {
  // npm passes no `pkg` for the project itself, and also asks for scripts that it doesn't have
  pkg ??= JSON.parse(readFileSync(join(path, 'package.json'), 'utf8'))
  if (pkg.scripts?.[event]) {
    const name = pkg._id || pkg.name || path
    log.warn('scripts', `${name}: skipped "${event}", because iOS can't run it. The package may not work.`)
  }
  return { args: [], code: 0, signal: null, stdout: '', stderr: '' }
}

const isInstaller = (file = '') =>
  /@npmcli\/arborist\/|\/npm\/lib\/commands\/(install|ci)\.js$/.test(file)

const load = Module._load
Module._load = function (request, parent, isMain) {
  const exports = load.call(this, request, parent, isMain)
  return request === '@npmcli/run-script' && isInstaller(parent?.filename)
    ? Object.assign(skipScript, exports)
    : exports
}

require('./node_modules/npm/lib/cli.js')(process)
