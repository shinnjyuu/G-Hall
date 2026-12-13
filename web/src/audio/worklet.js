// This file is served as an independent AudioWorklet module by Vite.
class HallProcessor extends AudioWorkletProcessor {
  constructor({ processorOptions: { module, plan, count } }) {
    super()
    const w = (this.w = new WebAssembly.Instance(module).exports)
    if (
      w.abi_version() !== 1 ||
      plan.byteLength > w.input_capacity() ||
      new DataView(plan).getUint32(12, true) !== sampleRate
    )
      throw Error('GHP1 / sample rate')
    const ptr = w.input_ptr()
    new Uint8Array(w.memory.buffer, ptr, plan.byteLength).set(new Uint8Array(plan))
    if (!w.prepare(plan.byteLength)) throw Error('GHP1 decode')
    const memory = (this.memory = w.memory.buffer)
    this.cap = w.block_capacity()
    this.left = new Float32Array(memory, w.left_ptr(), this.cap)
    this.right = new Float32Array(memory, w.right_ptr(), this.cap)
    this.meter = new Float32Array(memory, w.meter_ptr(), 24)
    this.packet = new Float32Array(24 + count * 24)
    this.rays = new Float32Array(memory, w.rays_ptr(), count * 24)
    this.total = 0
    this.port.onmessage = ({ data }) => {
      switch (data.type) {
        case 'camera':
          w.follow_camera(data.room, ...data.pos, data.yaw, data.pitch)
          break
        case 'transport':
          w.set_transport(data.cmd, +data.loop)
          break
        case 'select':
          w.select_room_mic(data.room, data.mic)
          break
        case 'pose':
          w.set_pose(data.kind, data.i, ...data.pos, ...data.rot)
          break
        case 'snapshot': {
          const { room, mic, instruments, mics } = data.layout
          for (let kind = 0; kind < 2; kind++) {
            const list = kind ? mics : instruments
            for (let i = 0; i < list.length; i++) {
              const p = list[i]
              if (p.animated) w.restore_pose(kind, i)
              else w.set_pose(kind, i, ...p.pos, ...p.rot)
              if (!kind && (p.model ?? 'pluck') === 'pluck') {
                w.set_pluck_params(i, p.pick, p.decay_s, p.damp, p.gain_db)
              }
            }
          }
          w.select_room_mic(room, mic)
          break
        }
        case 'pluck':
          w.set_pluck_params(data.i, ...data.params)
          break
        case 'note':
          w.trigger_note(data.i, data.pitch, 0.85)
          break
      }
    }
    this.port.postMessage('ready')
  }
  process(_inputs, outputs) {
    const out = outputs[0],
      n = out[0].length
    const a = this.packet,
      m = this.meter
    for (let start = 0; start < n; start += this.cap) {
      const len = Math.min(n - start, this.cap)
      if (!this.w.process(len) || this.w.memory.buffer !== this.memory) throw Error('DSP process / memory')
      for (let i = 0; i < len; i++) {
        out[0][start + i] = this.left[i]
        out[1][start + i] = this.right[i]
      }
      for (let ch = 0; ch < 2; ch++) {
        a[ch] = Math.max(a[ch], m[ch])
        a[ch + 2] += m[ch + 2] * m[ch + 2] * len
      }
      this.total += len
    }
    if (this.total >= sampleRate / 32) {
      a[2] = Math.sqrt(a[2] / this.total)
      a[3] = Math.sqrt(a[3] / this.total)
      for (let i = 4; i < 24; i++) a[i] = m[i]
      a.set(this.rays, 24)
      // Structured clone snapshots the same backing store each time.
      this.port.postMessage(a)
      this.total = 0
      a.fill(0, 0, 4)
    }
    return true
  }
}
registerProcessor('ghall', HallProcessor)
