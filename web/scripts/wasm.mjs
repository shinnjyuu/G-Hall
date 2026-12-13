import { spawnSync } from 'node:child_process'
import { copyFileSync, mkdirSync, statSync } from 'node:fs'
import { delimiter, join } from 'node:path'
import { fileURLToPath } from 'node:url'

const root = fileURLToPath(new URL('../../', import.meta.url))
const env = { ...process.env }
if (process.platform === 'win32') {
  env.RUSTUP_HOME ||= 'D:\\dev\\rustup'
  env.CARGO_HOME ||= 'D:\\dev\\cargo'
  env.CARGO_TARGET_DIR ||= 'D:\\dev\\cargo-target\\g-hall'
  env.TEMP = env.TMP = 'D:\\dev\\tmp'
  mkdirSync(env.TEMP, { recursive: true })
  const pathKey = Object.keys(env).find((k) => k.toLowerCase() === 'path') || 'Path'
  env[pathKey] = join(env.CARGO_HOME, 'bin') + delimiter + env[pathKey]
}
const target = 'wasm32-unknown-unknown'
const result = spawnSync('cargo', ['build', '-p', 'ghall-wasm', '--target', target, '--profile', 'live'], {
  cwd: root,
  env,
  stdio: 'inherit',
})
if (result.error) throw result.error
if (result.status !== 0) process.exit(result.status ?? 1)
const src = join(env.CARGO_TARGET_DIR || join(root, 'target'), target, 'live', 'ghall_wasm.wasm')
const dest = join(root, 'web', 'public', 'wasm')
mkdirSync(dest, { recursive: true })
copyFileSync(src, join(dest, 'ghall_wasm.wasm'))
console.log('G-Hall WASM synced:', statSync(src).size, 'bytes')
