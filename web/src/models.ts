import * as T from 'three'
import { GLTFLoader } from 'three/examples/jsm/loaders/GLTFLoader.js'
import type { Room, XYZ } from './project'

const loader = new GLTFLoader()
const library = new Map<string, Promise<T.Group>>()
const plates = new Map<string, T.Texture>()
// Independently usable GLBs embed the same baked swatches. Upload only one
// copy of each swatch across our shipped kit, including the shared ORM map.
function finishKit(name: string, model: T.Group) {
  if (!['golden_hall_v1', 'pro_studio_v1', 'concert_harp_v1', 'mic_xy_v1'].includes(name)) return model
  model.traverse((o) => {
    if (!(o instanceof T.Mesh)) return
    for (const material of [o.material].flat()) {
      for (const slot of [
        'map',
        'normalMap',
        'metalnessMap',
        'roughnessMap',
        'aoMap',
        'clearcoatRoughnessMap',
      ]) {
        const tex = material[slot] as T.Texture | undefined
        if (!tex || !tex.name || !/(base|normal|orm)$/.test(tex.name)) continue
        const id = tex.name + ':' + tex.colorSpace
        const existing = plates.get(id)
        if (existing) {
          material[slot] = existing
        } else {
          tex.anisotropy = 2
          plates.set(id, tex)
        }
      }
    }
  })
  return model
}
const aliases: Record<string, string> = { harp_v1: 'concert_harp_v1', xy_pair_v1: 'mic_xy_v1' }

// Load only local, validated identifiers. Shared geometry and materials stay
// resident for the four built-in models when switching projects.
export async function asset(id: string, fallback: () => T.Group, warn: (id: string) => void) {
  if (!id || !/^[a-z][a-z0-9_]{0,31}$/.test(id)) return fallback()
  const key = Object.hasOwn(aliases, id) ? aliases[id] : id
  try {
    if (!library.has(key))
      library.set(
        key,
        loader
          .loadAsync(import.meta.env.BASE_URL + 'assets/' + key + '.glb')
          .then((g) => finishKit(key, g.scene)),
      )
    const glb = (await library.get(key)!).clone()
    glb.userData.asset = key
    glb.traverse((o) => {
      if (o instanceof T.Mesh) o.userData.shared = true
    })
    return glb
  } catch {
    library.delete(key)
    warn(id)
    return fallback()
  }
}

function block(g: T.Group, color: number, size: XYZ, p: XYZ, metalness = 0.12) {
  const mesh = new T.Mesh(
    new T.BoxGeometry(...size),
    new T.MeshStandardMaterial({ color, metalness, roughness: 0.42 }),
  )
  mesh.position.set(...p)
  g.add(mesh)
  return mesh
}
export function simpleRoom(room: Room) {
  const g = new T.Group()
  const [w, h, d] = room.size
  const floor = block(g, 0x814727, [w, 0.08, d], [0, -0.04, 0])
  floor.name = 'Floor_Parquet'
  for (const s of [-1, 1]) {
    block(g, 0x391f18, [w, h, 0.02], [0, h / 2, (s * d) / 2])
    block(g, 0x391f18, [0.02, h, d], [(s * w) / 2, h / 2, 0])
    for (let i = 0; i < 22; i++) {
      const y = (h * (i + 0.5)) / 22
      block(g, i % 3 ? 0x966238 : 0x68452a, [w, h / 23, 0.05], [0, y, s * (d / 2 - 0.03)])
      block(g, i % 3 ? 0x68452a : 0x966238, [0.05, h / 23, d], [s * (w / 2 - 0.03), y, 0])
    }
  }
  return g
}
export function simpleObject(mic: boolean) {
  const g = new T.Group()
  if (mic) {
    block(g, 0x353438, [0.025, 1.2, 0.025], [0, -0.6, 0])
    for (const s of [-1, 1])
      block(g, 0xa6a29d, [0.043, 0.043, 0.26], [s * 0.06, 0, 0], 0.65).rotation.y = -s * 0.78
  } else {
    block(g, 0xa0581f, [0.74, 0.14, 0.25], [-0.14, -1.13, 0])
    block(g, 0xc58336, [0.12, 1.87, 0.12], [-0.48, -0.23, 0], 0.55)
    block(g, 0x8d4021, [0.18, 1.78, 0.18], [0.12, -0.28, 0]).rotation.z = -0.52
    block(g, 0xf3c87d, [1.15, 0.1, 0.11], [0, 0.59, 0], 0.7).rotation.z = -0.18
    for (let j = 0; j < 21; j++)
      block(g, 0xffe5b3, [0.006, 1.52 - j * 0.065, 0.006], [-0.36 + j * 0.04, -0.16 + j * 0.024, 0], 0.4)
  }
  return g
}

// Only adjust the visual support. The XY centre stays at the DSP position.
export function fitStand(model: T.Group, hall: boolean) {
  if (model.userData.asset !== 'mic_xy_v1') return
  const { y, z } = model.position
  const h = y - (hall && z < -11.455 ? 0.645 : 0)
  for (const part of model.children) {
    if (part.name.startsWith('Tripod_')) {
      part.visible = h > 0.58
      part.position.y = 1.2 - h
    } else if (part.name.startsWith('Stem_')) {
      part.visible = h > 0.58
      part.scale.y = (h - 0.328) / 0.872
      part.position.y = 0.304 * (part.scale.y - 1)
    }
  }
}

export function dispose(root: T.Object3D) {
  root.traverse((o) => {
    if (o instanceof T.SpotLight) o.dispose()
    if (o instanceof T.InstancedMesh) o.dispose()
    if (o.userData.shared) return
    if (o instanceof T.Mesh || o instanceof T.Points || o instanceof T.Line) {
      o.geometry.dispose()
      for (const m of [o.material].flat()) {
        if (m.map) m.map.dispose()
        m.dispose()
      }
    }
  })
  root.removeFromParent()
}
