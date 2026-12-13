export type XYZ = [number, number, number]
export interface Pose {
  id: string
  pos: XYZ
  rot: XYZ
  animated: boolean
}
export interface Pluck extends Pose {
  model?: 'pluck' | 'bell' | 'bowed' | 'flute' | 'gamelan' | 'jegog'
  pick: number
  decay_s: number
  damp: number
  gain_db: number
}
export interface Mic extends Pose {
  pattern: string
}
export interface Room {
  id: string
  size: XYZ
  t60: number
}
export interface Layout {
  instruments: Pluck[]
  mics: Mic[]
  room: number
  mic: number
}
export interface Project {
  visuals: Record<string, string>
  rate: number
  bpm: number
  bars: number
  score: number
  frames: number
  rooms: Room[]
  initial: Layout
  notes: { start: number; end: number; pitch: number }[]
  bytes: ArrayBuffer
}
export type Edit = { kind: 'inst' | 'mic'; index: number }

// Reads the UI projection of the worker-validated GHP1 bank. The worklet
// independently validates and decodes the same bytes in Rust.
export function readPlan(bytes: ArrayBuffer, visuals: Record<string, string>): Project {
  const d = new DataView(bytes)
  const decoder = new TextDecoder()
  let at = 0
  function take(size: number) {
    const i = at
    at += size
    return i
  }
  const u = () => d.getUint32(take(4), true)
  const b = () => d.getUint8(take(1))
  const f = () => d.getFloat64(take(8), true)
  const triple = (): XYZ => [f(), f(), f()]
  function id() {
    const n = b()
    return decoder.decode(new Uint8Array(bytes, take(n), n))
  }
  function pose(id: string): Pose {
    const count = u()
    const first = take(4)
    const pos = triple(),
      rot = triple()
    at = first + count * 52
    return { id, pos, rot, animated: count > 1 }
  }
  if (u() !== 0x31504847 || u() !== 1 || u() !== bytes.byteLength) throw Error('GHP1 版本或长度不匹配')
  const rate = u(),
    bpm = u(),
    bars = u(),
    score = u(),
    frames = u()
  const nr = u(),
    nm = u(),
    ni = u(),
    ne = u()
  const rooms = Array.from({ length: nr }, () => {
    const room = { id: id(), size: triple(), t60: f() }
    take(6 * 32)
    return room
  })
  const mics = Array.from({ length: nm }, () => {
    const name = id(),
      pattern = ['全指向', '心形', 'XY'][b()]
    return { ...pose(name), pattern }
  })
  const instruments: Pluck[] = Array.from({ length: ni }, () => ({
    ...pose(id()),
    pick: f(),
    decay_s: f(),
    damp: f(),
    gain_db: +(20 * Math.log10(d.getFloat32(take(4), true))).toFixed(3),
  }))
  const notes: Project['notes'] = []
  for (let i = 0; i < ne; i++) {
    const frame = u(),
      index = u()
    b()
    const pitch = b()
    if (pitch) {
      notes[index] = { start: frame, end: frame, pitch }
      take(8)
    } else notes[index].end = frame
  }
  // INS1 retains the legacy instrument records and adds ordered family controls.
  if (at + 4 <= bytes.byteLength && d.getUint32(at, true) === 0x31534e49) {
    take(4)
    const families = ['pluck', 'bell', 'bowed', 'flute', 'gamelan', 'jegog'] as const
    for (const instrument of instruments) {
      instrument.model = families[b()]
      if (!instrument.model) throw Error('未知的 INS1 乐器')
      take(8)
    }
  }
  // Optional EXP1: Rust owns the per-note expression; the projection needs only timing.
  if (at < bytes.byteLength) {
    if (u() !== 0x31505845) throw Error('未知的 GHP1 扩展')
    take(4)
    const count = u()
    if (count * 2 !== ne) throw Error('EXP1 演奏事件数量错误')
    take(count * 12)
  }
  if (at !== bytes.byteLength) throw Error('GHP1 事件表长度错误')
  return {
    visuals,
    rate,
    bpm,
    bars,
    score,
    frames,
    rooms,
    notes,
    initial: { instruments, mics, room: 0, mic: Math.min(1, nm - 1) },
    bytes,
  }
}

// Preserve comments, CRLF, note spelling, field order and all unrelated lines.
export function patchLine(
  source: string,
  kind: string,
  id: string,
  patch: Record<string, string>,
  removeKeys = false,
) {
  const line = new RegExp('^(\\s*)' + kind + '[ \\t]+' + id + '(?=[ \\t])')
  const key = new RegExp('^\\s*key[ \\t]+' + id + '(?=[ \\t])')
  return source
    .split('\n')
    .filter((s) => !removeKeys || !key.test(s))
    .map((s) => {
      if (!line.test(s)) return s
      const cut = s.indexOf('//')
      const prefix = cut < 0 ? s : s.slice(0, cut)
      return (
        prefix.replace(/(\s)([a-z_]+)=([^\s]+)/g, (old, space, name) =>
          Object.hasOwn(patch, name) ? space + name + '=' + patch[name] : old,
        ) + (cut < 0 ? '' : s.slice(cut))
      )
    })
    .join('\n')
}
