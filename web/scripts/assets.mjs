import { spawnSync } from 'node:child_process'
import { fileURLToPath } from 'node:url'

const cwd = fileURLToPath(new URL('../../', import.meta.url))
const blender = process.env.BLENDER_BIN || String.raw`D:\soft\Steam\steamapps\common\Blender\blender.exe`
const result = spawnSync(
  blender,
  [
    '--background',
    '--factory-startup',
    '--threads',
    '2',
    '--python-exit-code',
    '1',
    '--python',
    'assets/blender/build_assets.py',
  ],
  { cwd, windowsHide: true, stdio: 'inherit' },
)
if (result.error) throw result.error
process.exitCode = result.status ?? 1
