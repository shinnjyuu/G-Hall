import { readFile } from 'node:fs/promises'
import assert from 'node:assert/strict'
import { performance } from 'node:perf_hooks'

const wasm = await readFile(new URL('../public/wasm/ghall_wasm.wasm', import.meta.url))
const module = await WebAssembly.compile(wasm)
const source = await readFile(new URL('../../examples/m1.ghall', import.meta.url))
const compiler = new WebAssembly.Instance(module).exports
const audio = new WebAssembly.Instance(module).exports
function send(api, data) {
  assert(data.length <= api.input_capacity())
  const ptr = api.input_ptr()
  new Uint8Array(api.memory.buffer, ptr, data.length).set(data)
}
assert.equal(compiler.abi_version(), 1)
send(compiler, Buffer.from('ghall 1\ninvalid'))
assert.equal(compiler.compile_project(15), 0)
assert.match(
  new TextDecoder().decode(new Uint8Array(compiler.memory.buffer, compiler.plan_ptr(), compiler.plan_len())),
  /^2:1 \[E_KIND\]/,
)
send(compiler, source)
const size = compiler.compile_project(source.length)
assert(size > 0)
const plan = new Uint8Array(compiler.memory.buffer, compiler.plan_ptr(), size)
assert.equal(new TextDecoder().decode(plan.subarray(0, 4)), 'GHP1')
send(audio, plan)
assert.equal(audio.prepare(size), 1)
const memory = audio.memory.buffer
const left = new Float32Array(memory, audio.left_ptr(), audio.block_capacity())
const right = new Float32Array(memory, audio.right_ptr(), audio.block_capacity())
const meters = new Float32Array(memory, audio.meter_ptr(), 24)
const rays = new Float32Array(memory, audio.rays_ptr(), 24)
assert.equal(audio.set_pose(0, 0, -0.5, 1.2, -1.5, 90, 0, 0), 1)
assert.equal(audio.set_pose(1, 0, 0.6, 1.2, -0.5, 0, 0, 0), 1)
assert.equal(audio.set_pose(1, 0, NaN, 0, 0, 0, 0, 0), 0)
assert.equal(audio.set_pluck_params(0, 0.25, 3, 0.2, -13), 1)
assert.equal(audio.set_transport(1, 1), 1)
let energy = 0,
  side = 0,
  frames = 0,
  max = 0
const timings = []
for (let i = 0; i < 4500; i++) {
  if (i === 500) assert.equal(audio.select_room_mic(1, 2), 1)
  if (i === 1000) assert.equal(audio.trigger_note(0, 64, 0.8), 1)
  if (i === 1500) assert.equal(audio.select_room_mic(0, 0), 1)
  const n = i < 4 ? [64, 256, 512, 31][i] : 128
  const before = performance.now()
  assert.equal(audio.process(n), 1)
  const ms = performance.now() - before
  if (i >= 200) timings.push(ms)
  assert.equal(memory, audio.memory.buffer)
  for (let j = 0; j < n; j++) {
    const l = left[j],
      r = right[j]
    assert(Number.isFinite(l) && Number.isFinite(r))
    energy += l * l + r * r
    side += (l - r) ** 2
    max = Math.max(max, Math.abs(l), Math.abs(r))
  }
  frames += n
}
assert(energy > 0 && side > 0 && max <= 1)
assert(meters.every(Number.isFinite) && meters[6] === 0 && meters[7] === 0)
assert.equal(meters[4], frames % 480000)
assert(rays.every(Number.isFinite))
assert.equal(rays[0], -0.5)
assert(Math.abs(rays[3] - 0.6) < 0.0001)
for (const [i, x] of [-9.55, 9.55, 0, 17.75, -24.45, 24.45].entries()) {
  assert(Math.abs(rays[6 + 3 * i + Math.floor(i / 2)] - x) < 1e-4)
}
// Exercise the very same block adapter Vite serves, including an odd-sized
// quantum and one larger than the fixed Rust scratch buffer. Only the browser
// globals and structured-clone MessagePort are stubbed out.
const packets = []
let Processor
globalThis.sampleRate = 48000
globalThis.AudioWorkletProcessor = class {
  port = { postMessage: (message) => packets.push(structuredClone(message)) }
}
globalThis.registerProcessor = (name, processor) => {
  assert.equal(name, 'ghall')
  Processor = processor
}
await import('../src/audio/worklet.js')
const worklet = new Processor({ processorOptions: { module, plan: plan.slice().buffer, count: 1 } })
assert.equal(packets.shift(), 'ready')
const sendControl = (data) => worklet.port.onmessage({ data })
sendControl({ type: 'pose', kind: 0, i: 0, pos: [1, 1, -1], rot: [45, 0, 0] })
sendControl({
  type: 'snapshot',
  layout: {
    instruments: [{ animated: true, pick: 0.25, decay_s: 2, damp: 0.23, gain_db: -12 }],
    mics: [{ pos: [0, 1.2, 1.2], rot: [0, 0, 0] }],
    room: 1,
    mic: 0,
  },
})
sendControl({ type: 'select', room: 1, mic: 1 })
sendControl({ type: 'pluck', i: 0, params: [0.23, 3, 0.2, -12] })
sendControl({ type: 'note', i: 0, pitch: 60 })
const quanta = [1, 31, 64, 128, 256, 511, 512, 2048, 4099]
let rendered = 0
for (const n of quanta) {
  const output = [new Float32Array(n).fill(NaN), new Float32Array(n).fill(NaN)]
  assert.equal(worklet.process([], [output]), true)
  for (const channel of output) assert(channel.every(Number.isFinite))
  rendered += n
}
assert(packets[0][0] > 0 && packets[0][1] > 0 && packets[0][8] > 0)
assert.equal(packets[0][4], 0)
assert.equal(packets[0][24], 0)
sendControl({ type: 'transport', cmd: 2, loop: true })
const out = [new Float32Array(2049), new Float32Array(2049)]
assert(worklet.process([], [out]))
assert.equal(packets.at(-1)[4], 2049)
assert.equal(packets.at(-1)[5], 1)
assert(packets.every((p) => p.length === 48 && p.every(Number.isFinite)))
console.log('Worklet adapter OK:', quanta.length + 1, 'quanta,', rendered + 2049, 'frames')
timings.sort((a, b) => a - b)
console.log(
  JSON.stringify({
    wasmBytes: wasm.length,
    planBytes: size,
    blocks: 4500,
    frames,
    peak: max,
    rms: Math.sqrt(energy / (2 * frames)),
    sideEnergy: side,
    rayPoints: 8,
    nonFinite: meters[6],
    clipped: meters[7],
    memoryBytes: memory.byteLength,
    process128P99ms: timings[Math.floor(timings.length * 0.99)],
  }),
)

// Exercise the two shipped scores through a moving XY receiver, a preset
// lock and a return to the camera. The scene never travels into the worklet.
for (const [name, visual, near] of [
  ['recital', 'golden_hall_v1', [0.42, 1.845, -14.15]],
  ['control_room', 'pro_studio_v1', [1.12, 1.16, 1.89]],
]) {
  const src = await readFile(new URL('../../examples/' + name + '.ghall', import.meta.url), 'utf8')
  function compile(text) {
    const data = Buffer.from(text)
    send(compiler, data)
    const n = compiler.compile_project(data.length)
    assert(n > 0)
    return new Uint8Array(compiler.memory.buffer, compiler.plan_ptr(), n).slice()
  }
  const bank = compile(src)
  const metadata = new TextDecoder().decode(
    new Uint8Array(compiler.memory.buffer, compiler.visual_ptr(), compiler.visual_len()),
  )
  for (const id of [visual, 'concert_harp_v1', 'mic_xy_v1']) assert(metadata.includes(' ' + id + '\n'))
  assert.deepEqual(compile(src.replace(/ visual=\w+/g, '')), bank)
  const w = new WebAssembly.Instance(module).exports
  send(w, bank)
  assert.equal(w.prepare(bank.length), 1)
  const buffer = w.memory.buffer
  const channels = [w.left_ptr(), w.right_ptr()].map((ptr) => new Float32Array(buffer, ptr, 128))
  const meter = new Float32Array(buffer, w.meter_ptr(), 24)
  const paths = new Float32Array(buffer, w.rays_ptr(), 24)
  let listener,
    peak = 0,
    step = 0,
    sum = 0,
    updates = 0
  const prev = [0, 0]
  assert.equal(w.set_transport(1, 1), 1)
  for (let block = 0; block < 3000; block++) {
    if (block === 1200) {
      listener = near
      assert.equal(w.select_room_mic(0, 0), 1)
    } else if (block % 8 === 0 && (block < 1200 || block >= 1800)) {
      const t = block / 375
      listener =
        name === 'recital'
          ? [
              4.7 * Math.sin(t * 0.154),
              2.52 + 2.05 * (1 - Math.cos(t * 0.203)),
              -6.92 - 1.17 * Math.sin(t * 0.154) ** 2,
            ]
          : [
              0.86 * Math.sin(t * 0.154),
              1.54 + 0.32 * (1 - Math.cos(t * 0.203)),
              3.08 - 0.46 * Math.sin(t * 0.154) ** 2,
            ]
      assert.equal(w.follow_camera(0, ...listener, -12 * Math.sin(t * 0.154), -3 * t), 1)
      updates++
    }
    assert.equal(w.process(128), 1)
    assert.equal(w.memory.buffer, buffer)
    assert(paths.every(Number.isFinite))
    assert(listener.every((v, i) => Math.abs(v - paths[i + 3]) < 0.0001))
    for (let ch = 0; ch < 2; ch++)
      for (const sample of channels[ch]) {
        assert(Number.isFinite(sample))
        step = Math.max(step, Math.abs(sample - prev[ch]))
        prev[ch] = sample
        peak = Math.max(peak, Math.abs(sample))
        sum += sample * sample
      }
  }
  assert.equal(meter[6], 0)
  assert.equal(meter[7], 0)
  assert(sum > 0 && peak < 1 && step < 0.2)
  console.log(
    JSON.stringify({
      name,
      updates,
      frames: meter[4],
      peak,
      maxSampleDelta: step,
      clipped: meter[7],
      nonFinite: meter[6],
    }),
  )
}

// M4 compiles a mixed-family plan on one instance and decodes it on a fresh
// worklet instance. Exercise each new driver without waiting for bar nine.
{
  const score = await readFile(new URL('../../examples/abyssal_chimes.ghall', import.meta.url))
  send(compiler, score)
  const n = compiler.compile_project(score.length)
  assert(n > 0)
  const bank = new Uint8Array(compiler.memory.buffer, compiler.plan_ptr(), n)
  assert.equal(new DataView(bank.buffer, bank.byteOffset).getUint32(40, true), 14)
  const w = new WebAssembly.Instance(module).exports
  send(w, bank)
  assert.equal(w.prepare(n), 1)
  const buffer = w.memory.buffer
  for (const i of [2, 4, 12]) {
    assert.equal(w.set_pluck_params(i, 0.2, 2, 0.3, -12), 0)
    assert.equal(w.trigger_note(i, 62, 0.48), 1)
  }
  const meter = new Float32Array(buffer, w.meter_ptr(), 24)
  for (let i = 0; i < 192; i++) {
    assert.equal(w.process(128), 1)
    assert.equal(w.memory.buffer, buffer)
    assert(meter.every(Number.isFinite))
  }
  assert(meter[0] > 0 && meter[1] > 0 && meter[6] === 0 && meter[7] === 0)
  console.log('Abyssal Chimes: 14 instruments, 3 manual attacks, fixed WASM memory')
}
