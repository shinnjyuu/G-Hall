import * as T from 'three'
import type { XYZ, Room } from './project'

export type Mode = 'fixed' | 'film' | 'plan'
export type Shot = { name: string; eye: XYZ; target: XYZ; fov: number }
export const moves = ['慢速推轨', '弧形升降', '导演巡演']

export function angles(room: Room, studio: boolean, source: XYZ): Shot[] {
  const [x, y, z] = source
  const [w, h, d] = room.size
  const close: Shot = {
    name: studio ? '乐器特写位' : '舞台近景',
    eye: studio ? [x - 2.36, y + 0.26, z + 1.47] : [x - 1.65, y + 0.18, z + 3.49],
    target: [x, y - 0.21, z],
    fov: studio ? 55 : 43,
  }
  const shots: Shot[] = studio
    ? [
        { name: '调音台主控位', eye: [0, 1.64, 2.91], target: [0, 1.425, -1.48], fov: 40 },
        close,
        { name: '侧角暖光位', eye: [-2.28, 1.56, 2.62], target: [1.16, 1.33, -0.61], fov: 57 },
      ]
    : [
        { name: '黄金听众席', eye: [0, 2.22, -0.15], target: [0, 5.52, -15.7], fov: 59 },
        close,
        { name: '包厢俯瞰', eye: [-3.6, 6.31, 10.8], target: [0, 4.72, -13.8], fov: 51 },
        { name: '舞台回望', eye: [1.88, 2.41, -17.64], target: [-0.86, 4.84, 6.8], fov: 63 },
      ]
  // Custom rooms use the same framing ratios, with the close-up anchored
  // to the actual soloist. Nothing is scaled in the scene graph.
  const canonical = studio ? [6, 3.5, 8] : [19.1, 17.75, 48.9]
  for (const shot of shots) {
    if (shot !== close)
      for (const p of [shot.eye, shot.target]) {
        p[0] *= w / canonical[0]
        p[1] *= h / canonical[1]
        p[2] *= d / canonical[2]
      }
    constrain(shot.eye, room)
    if (new T.Vector3(...shot.eye).distanceTo(new T.Vector3(...shot.target)) < 0.02) shot.eye[2] += d * 0.015
  }
  return shots
}

export function constrain(p: XYZ, room: Room) {
  const [w, h, d] = room.size
  p[0] = T.MathUtils.clamp(p[0], -w * 0.477, w * 0.477)
  p[1] = T.MathUtils.clamp(p[1], h * 0.022, h * 0.953)
  p[2] = T.MathUtils.clamp(p[2], -d * 0.477, d * 0.477)
  return p
}

function mix(a: XYZ, b: XYZ, t: number): XYZ {
  return a.map((v, i) => T.MathUtils.lerp(v, b[i], t)) as XYZ
}
export function dolly(shots: Shot[], index: number, seconds: number, studio: boolean, room: Room): Shot {
  const q = shots[0],
    t = seconds
  if (index === 0) {
    const s = (1 - Math.cos((t * Math.PI) / 15)) * 0.5
    const eye = mix(q.eye, studio ? [0.05, 1.6, 2.05] : [0.37, 2.25, -10.85], s)
    return {
      ...q,
      eye: constrain(eye, room),
      target: mix(q.target, studio ? [0, 1.61, -2.24] : [0, 2.19, -15.2], s),
      fov: q.fov - 5 * s,
    }
  }
  if (index === 1) {
    const u = Math.sin(t * 0.154),
      lift = 1 - Math.cos(t * 0.203)
    const eye: XYZ = studio
      ? [0.86 * u, 1.54 + 0.32 * lift, 3.08 - 0.46 * u * u]
      : [4.7 * u, 2.52 + 2.05 * lift, -6.92 - 1.17 * u * u]
    return {
      ...q,
      eye: constrain(eye, room),
      target: studio ? [0, 1.35, -1.8] : [0, 3, -15.4],
      fov: studio ? 50 : 56,
    }
  }
  // A held master, a detail and a high wide. The quintic dissolve into the
  // next framing stops both velocity and acceleration at the two ends.
  const order = [0, 1, 0, 2]
  const i = Math.floor(t / 10) % order.length
  const a = shots[order[i]],
    b = shots[order[(i + 1) % order.length]]
  const s = T.MathUtils.smootherstep(t % 10, 4, 10)
  return {
    ...a,
    eye: mix(a.eye, b.eye, s),
    target: mix(a.target, b.target, s),
    fov: T.MathUtils.lerp(a.fov, b.fov, s),
  }
}
