// Optional end-to-end test, using an external Playwright Core installation.
// Never launches a desktop browser, touches the OS clipboard or plays sound.
import assert from 'node:assert/strict'
import { createRequire } from 'node:module'
import { basename, join } from 'node:path'
import { tmpdir } from 'node:os'
import { fileURLToPath } from 'node:url'
import { mkdir, readFile } from 'node:fs/promises'

const { chromium } = createRequire(import.meta.url)(process.env.PLAYWRIGHT_CORE || 'playwright-core')
const shell = process.env.CHROME_HEADLESS_SHELL || ''
assert.match(basename(shell), /^chrome-headless-shell(\.exe)?$/i)
const port = Number(process.env.GHALL_PORT || 4173)
assert(Number.isInteger(port) && port > 0 && port < 65536)
const captures = join(tmpdir(), 'ghall-cinema')
await mkdir(captures, { recursive: true })
const browser = await chromium.launch({
  executablePath: shell,
  headless: true,
  args: [
    '--mute-audio',
    '--in-process-gpu',
    '--use-angle=swiftshader',
    '--enable-unsafe-swiftshader',
    '--disable-extensions',
    '--renderer-process-limit=1',
    '--no-first-run',
  ],
})
try {
  const page = await browser.newPage({
    viewport: { width: 1280, height: 752 },
    deviceScaleFactor: 1,
    reducedMotion: 'reduce',
  })
  page.setDefaultTimeout(90000)
  const errors = []
  page.on('pageerror', (e) => errors.push(e.message))
  page.on('console', (m) => {
    if (m.type() === 'error') errors.push(m.text())
  })
  await page.addInitScript(() => {
    Object.defineProperty(navigator, 'clipboard', {
      value: {
        writeText: async (text) => {
          window.testCopy = text
        },
      },
    })
  })
  const screenshot = async (name) => {
    // Wait for pending and newly submitted GL commands, even on software WebGL.
    await page.evaluate(async () => {
      const gl = document.querySelector('#stage canvas')?.getContext('webgl2')
      if (!gl) return
      const frame = () => new Promise((resolve) => requestAnimationFrame(resolve))
      for (let i = 0; i < 2; i++) {
        await frame()
        const sync = gl.fenceSync(gl.SYNC_GPU_COMMANDS_COMPLETE, 0)
        gl.flush()
        while (gl.clientWaitSync(sync, 0, 0) === gl.TIMEOUT_EXPIRED) await frame()
        gl.deleteSync(sync)
      }
      await frame()
    })
    await page.screenshot({ path: join(captures, name + '.jpg'), quality: 95 })
  }
  const click = (id) => page.click('#' + id)
  const pick = (id, value) => page.selectOption('#' + id, String(value))
  const waitTitle = (title) =>
    page.waitForFunction(
      (title) =>
        document.title.startsWith(title) &&
        document.querySelector('#loading').hidden &&
        !document.querySelector('#player').hidden,
      title,
    )
  const source = () => page.inputValue('#text')
  const waitPose = (xyz) =>
    page.waitForFunction((xyz) => document.querySelector('#pose').textContent.includes(xyz), xyz)
  const pose = () => page.textContent('#pose')
  const waitMotion = async () => {
    const from = await pose()
    await page.waitForFunction((from) => document.querySelector('#pose').textContent !== from, from)
    console.log('Receiver', from, '→', await pose())
  }
  await page.goto('http://127.0.0.1:' + port + '/')
  await page.waitForSelector('#features .feature')
  assert.equal(await page.locator('#features .feature').count(), 2)
  await screenshot('hub')
  const sample = fileURLToPath(new URL('../../examples/recital.ghall', import.meta.url))
  await page.setInputFiles('#file', sample)
  await waitTitle('recital')
  assert.equal(await source(), (await readFile(sample, 'utf8')).replaceAll('\r\n', '\n'))

  for (const [scene, title, asset, shots, origin, near] of [
    ['recital', '维也纳', 'golden_hall_v1', 4, '0.00 / 2.22 / -0.15', '0.42 / 1.85 / -14.15'],
    ['control', '专业录音', 'pro_studio_v1', 3, '0.00 / 1.64 / 2.91', '1.12 / 1.16 / 1.89'],
  ]) {
    await pick('switch', scene)
    await waitTitle(title)
    assert.equal(
      await page.getAttribute('#stage', 'data-assets'),
      asset + ' concert_harp_v1 mic_xy_v1 mic_xy_v1 mic_xy_v1',
    )
    assert.equal(await page.inputValue('#listen'), 'follow')
    assert.equal(await page.getAttribute('#rays', 'aria-pressed'), 'false')
    assert.equal(await page.locator('#angle option').count(), shots)
    await page.keyboard.press('h')
    await page.waitForSelector('#player.clean')
    for (let i = 0; i < shots; i++) {
      // The UI is hidden for clean stills. Restore it to change shots.
      if (i) {
        await page.keyboard.press('h')
        await pick('angle', i)
        await page.keyboard.press('h')
      }
      await screenshot(scene + '-fixed-' + i)
    }
    await page.keyboard.press('h')
    await pick('angle', 0)
    await click('play')
    await waitPose(origin)
    await page.emulateMedia({ reducedMotion: 'no-preference' })
    await pick('angle', 1)
    await waitMotion()
    await page.waitForTimeout(1650)
    assert(!(await pose()).includes(origin))
    await pick('mode', 'film')
    assert.equal(await page.locator('#angle option').count(), 3)
    await page.waitForTimeout(2100)
    await waitMotion()
    await pick('angle', 1)
    await page.waitForTimeout(1800)
    await waitMotion()
    await screenshot(scene + '-crane')
    await pick('listen', 0)
    await waitPose(near)
    await pick('angle', 2)
    await page.waitForTimeout(1850)
    assert((await pose()).includes(near))
    await pick('listen', 1)
    await waitPose(scene === 'recital' ? '0.00 / 1.62 / -6.40' : '-0.22 / 1.50 / 2.27')
    await pick('listen', 2)
    await waitPose(scene === 'recital' ? '0.00 / 2.10 / 12.50' : '-1.77 / 1.44 / 3.10')
    await pick('listen', 'follow')
    // Software rendering can take longer than the director's first hold.
    // Confirm the DSP has left the far mic even if that hold has elapsed.
    await page.waitForFunction(
      (far) => !document.querySelector('#pose').textContent.includes(far),
      scene === 'recital' ? '0.00 / 2.10 / 12.50' : '-1.77 / 1.44 / 3.10',
    )
    await waitMotion()
    await page.waitForTimeout(1800)
    await screenshot(scene + '-director')
    const stats = await page.textContent('#levels')
    assert.match(stats, /异常 0 · 削波 0/)
    await click('play')
    await click('loop')
    assert.equal(await page.getAttribute('#loop', 'aria-pressed'), 'false')
    await click('loop')
    console.log(scene, shots, 'fixed, dolly, crane, director, mic lock', stats)
    await page.emulateMedia({ reducedMotion: 'reduce' })
  }

  await pick('switch', 'recital')
  await waitTitle('维也纳')
  await pick('mode', 'plan')
  for (const [id, dx, dy] of [
    ['harp', 42, -28],
    ['mid', -30, 53],
  ]) {
    const selector = '.pin[data-id="' + id + '"]'
    await page.waitForFunction((s) => document.querySelector(s)?.style.left, selector)
    const pos = async () =>
      (await source())
        .split('\n')
        .find((line) => line.startsWith((id === 'harp' ? 'inst ' : 'mic ') + id + ' '))
        .match(/pos=(\S+)/)[1]
    const before = await pos()
    const rect = await page.locator(selector).boundingBox()
    const x = rect.x + rect.width / 2,
      y = rect.y + rect.height / 2
    await page.mouse.move(x, y)
    await page.mouse.down()
    await page.mouse.move(x + dx, y + dy, { steps: 3 })
    await page.mouse.up()
    const after = await pos()
    assert.notEqual(before, after)
    assert.equal(before.split(',')[1], after.split(',')[1])
    console.log('Arrange', id, before, '→', after)
  }
  assert.notEqual(await page.inputValue('#switch'), 'recital')
  await click('rays')
  await screenshot('arrange')
  await click('code')
  const saved = await source()
  await click('copy')
  assert.equal(await page.evaluate(() => window.testCopy), saved)
  const download = page.waitForEvent('download')
  await click('export')
  const file = await download
  assert.match(file.suggestedFilename(), /\.ghall$/)
  assert.equal((await readFile(await file.path(), 'utf8')).replaceAll('\r\n', '\n'), saved)
  await page.fill('#text', saved.replace('ghall 1', 'ghall 2'))
  await click('apply')
  await page.waitForSelector('#diagnostic.error')
  assert.match(await page.textContent('#diagnostic'), /^1:\d+ \[E_VERSION\]/)
  await page.fill('#text', saved.replace('bpm=96', 'bpm=90'))
  await click('apply')
  await page.waitForSelector('#drawer', { state: 'hidden' })
  await page.waitForSelector('#loading', { state: 'hidden' })
  assert.match(await source(), /bpm=90/)
  await click('home')
  await click('new')
  await page.fill('#dialog-body input', 'QA')
  await click('confirm')
  await waitTitle('QA')
  await click('more')
  await page.locator('#menu button').first().click()
  await waitTitle('QA · 副本')
  await click('home')
  // Simulate a broken local asset without masking any unexpected HTTP errors.
  await page.route('**/assets/missing_harp.glb', (route) =>
    route.fulfill({ status: 200, body: 'missing model' }),
  )
  await page.evaluate(
    (source) => {
      const dataTransfer = new DataTransfer()
      dataTransfer.items.add(new File([source], 'drop.ghall'))
      document.dispatchEvent(new DragEvent('drop', { dataTransfer, bubbles: true, cancelable: true }))
    },
    saved.replace('concert_harp_v1', 'missing_harp'),
  )
  await waitTitle('drop')
  assert.match(await page.getAttribute('#stage', 'data-assets'), /placeholder/)
  await page.reload()
  await page.waitForSelector('#library .personal')
  assert.equal(await page.locator('#library .personal').count(), 5)
  // Inspect the real XY assembly from the existing studio close-up. This
  // throwaway project lives only in the isolated headless test context.
  const studio = await readFile(new URL('../../examples/control_room.ghall', import.meta.url), 'utf8')
  const close = studio.replace(
    /mic near model=xy pos=\S+ rot=\S+/,
    'mic near model=xy pos=-0.148,1.396,2.90 rot=-118,0,0',
  )
  assert.notEqual(close, studio)
  await page.setInputFiles('#file', {
    name: 'mic-macro.ghall',
    mimeType: 'text/plain',
    buffer: Buffer.from(close),
  })
  await waitTitle('mic-macro')
  await pick('angle', 1)
  await pick('listen', 0)
  await page.keyboard.press('h')
  await screenshot('mic-macro')
  assert.deepEqual(errors, [])
  console.log(
    'Import, switch, drag, save, copy, export, edit, create, duplicate, drop, fallback, persistence OK. Stills in',
    captures,
  )
} finally {
  await browser.close()
}
