import type { Layout, Pose, Project, Pluck } from '../project'
import workletUrl from './worklet.js?url'

const compiled = fetch(import.meta.env.BASE_URL + 'wasm/ghall_wasm.wasm').then(async (res) => {
  if (!res.ok) throw Error('未找到 ghall_wasm.wasm，请运行 pnpm run build:wasm')
  return WebAssembly.compile(await res.arrayBuffer())
})

const worker = new Worker(new URL('../compiler.worker.ts', import.meta.url), { type: 'module' })
let sequence = 0
export async function compile(source: string): Promise<Project> {
  const module = await compiled
  const id = ++sequence
  return new Promise((resolve, reject) => {
    const result = (e: MessageEvent) => {
      if (e.data.id !== id) return
      cleanup()
      if (e.data.error) reject(Error(e.data.error))
      else resolve(e.data.project)
    }
    const failed = (e: ErrorEvent) => {
      cleanup()
      reject(Error(e.message || '编译器启动失败'))
    }
    function cleanup() {
      worker.removeEventListener('message', result)
      worker.removeEventListener('error', failed)
    }
    worker.addEventListener('message', result)
    worker.addEventListener('error', failed)
    worker.postMessage({ id, source, module: id === 1 ? module : undefined })
  })
}

export class AudioHost {
  private context?: AudioContext
  private node?: AudioWorkletNode
  private init?: Promise<void>
  private poses = new Map<string, object>()
  private timer = 0
  private generation = 0
  onMeter: (packet: Float32Array) => void = () => {}
  onError: (error: Error) => void = () => {}
  get ready() {
    return !!this.node
  }
  async start(p: Project, layout: Layout) {
    if (!this.context) {
      const ctx = (this.context = new AudioContext({ latencyHint: 'interactive', sampleRate: p.rate }))
      const generation = this.generation
      this.init = Promise.all([ctx.audioWorklet.addModule(workletUrl), compiled]).then(async ([, module]) => {
        if (generation !== this.generation) return
        const node = new AudioWorkletNode(ctx, 'ghall', {
          numberOfInputs: 0,
          numberOfOutputs: 1,
          outputChannelCount: [2],
          processorOptions: { module, plan: p.bytes, count: layout.instruments.length },
        })
        await new Promise<void>((resolve, reject) => {
          const timeout = window.setTimeout(() => reject(Error('音频线程启动超时')), 8000)
          node.onprocessorerror = () => {
            window.clearTimeout(timeout)
            const error = Error('音频线程运行失败')
            reject(error)
            if (this.node === node) {
              this.close()
              this.onError(error)
            }
          }
          node.port.onmessage = (e) => {
            if (e.data === 'ready') {
              window.clearTimeout(timeout)
              resolve()
            } else if (this.node === node) this.onMeter(e.data)
          }
          node.connect(ctx.destination)
        })
        if (generation !== this.generation) return
        this.node = node
        this.sync(layout)
      })
    }
    const current = this.context
    try {
      await Promise.all([current.resume(), this.init])
    } catch (e) {
      if (this.context !== current) return
      this.close()
      throw e
    }
  }
  close() {
    this.generation++
    clearTimeout(this.timer)
    this.timer = 0
    this.poses.clear()
    this.node?.disconnect()
    this.node?.port.close()
    this.node = undefined
    void this.context?.close()
    this.context = undefined
    this.init = undefined
  }
  transport(cmd: number, loop: boolean) {
    this.node?.port.postMessage({ type: 'transport', cmd, loop })
  }
  select(room: number, mic: number) {
    this.poses.delete('camera')
    this.node?.port.postMessage({ type: 'select', room, mic })
  }
  follow(room: number, pos: number[], yaw: number, pitch: number, immediate = false) {
    if (!this.node) return
    this.poses.set('camera', { type: 'camera', room, pos, yaw, pitch })
    if (immediate) this.flush()
    else if (!this.timer) this.timer = window.setTimeout(() => this.flush(), 18)
  }
  trigger(i: number, pitch = 60) {
    this.node?.port.postMessage({ type: 'note', i, pitch })
  }
  pluck(i: number, p: Pluck) {
    this.node?.port.postMessage({ type: 'pluck', i, params: [p.pick, p.decay_s, p.damp, p.gain_db] })
  }
  pose(kind: number, i: number, p: Pose) {
    if (!this.node) return
    this.poses.set(kind + '-' + i, { type: 'pose', kind, i, pos: [...p.pos], rot: [...p.rot] })
    if (!this.timer) this.timer = window.setTimeout(() => this.flush(), 18)
  }
  private flush() {
    clearTimeout(this.timer)
    this.timer = 0
    for (const msg of this.poses.values()) this.node?.port.postMessage(msg)
    this.poses.clear()
  }
  sync(layout: Layout) {
    // One message for the entire snapshot. No render quantum can hear a
    // new source position with the previous snapshot's mic or parameters.
    clearTimeout(this.timer)
    this.timer = 0
    this.poses.clear()
    this.node?.port.postMessage({ type: 'snapshot', layout })
  }
}
