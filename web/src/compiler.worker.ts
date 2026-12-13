import { readPlan } from './project'

type Compiler = WebAssembly.Exports & {
  memory: WebAssembly.Memory
  abi_version(): number
  input_capacity(): number
  input_ptr(): number
  compile_project(length: number): number
  plan_ptr(): number
  plan_len(): number
  visual_ptr(): number
  visual_len(): number
}
let wasm: Compiler
const worker = self as unknown as { postMessage: (t: unknown, transfer?: Transferable[]) => void }
self.onmessage = ({ data }: { data: { module?: WebAssembly.Module; source: string; id: number } }) => {
  const { id, source, module } = data
  try {
    if (module) wasm = new WebAssembly.Instance(module).exports as Compiler
    if (wasm.abi_version() !== 1) throw Error('不兼容的 WASM ABI')
    const input = new TextEncoder().encode(source)
    if (input.length > wasm.input_capacity()) throw Error('源码不能超过 1 MiB')
    const ptr = wasm.input_ptr()
    new Uint8Array(wasm.memory.buffer, ptr, input.length).set(input)
    const n = wasm.compile_project(input.length)
    const out = wasm.plan_ptr()
    const bytes = wasm.memory.buffer.slice(out, out + wasm.plan_len()) as ArrayBuffer
    if (!n) throw Error(new TextDecoder().decode(bytes))
    const meta = new Uint8Array(wasm.memory.buffer, wasm.visual_ptr(), wasm.visual_len())
    const visuals = Object.fromEntries(
      new TextDecoder()
        .decode(meta)
        .split('\n')
        .filter(Boolean)
        .map((line) => line.split(' ')),
    )
    worker.postMessage({ id, project: readPlan(bytes, visuals) }, [bytes])
  } catch (e) {
    worker.postMessage({ id, error: String((e as Error).message) })
  }
}
