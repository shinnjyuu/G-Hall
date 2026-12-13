import * as T from 'three'
import { angles, dolly, type Mode, type Shot } from './cameras'
import { asset, dispose, fitStand, simpleObject, simpleRoom } from './models'
import { Cinema, illuminate, varnish } from './cinema'
import type { Edit, Layout, Project, XYZ } from './project'

interface Prop {
  edit: Edit
  model: T.Group
  marker: HTMLButtonElement
}
type CameraPose = { pos: XYZ; yaw: number; pitch: number }
type Lens = { eye: T.Vector3; rotation: T.Quaternion; fov: number }

export class Theatre {
  private renderer = new T.WebGLRenderer({ antialias: true, alpha: false, powerPreference: 'low-power' })
  private camera = new T.PerspectiveCamera(50, 1, 0.025, 480)
  private scene = new T.Scene()
  private cinema: Cinema
  private group = new T.Group()
  private optics = new T.PerspectiveCamera()
  private room!: T.Group
  private lights!: T.Group
  private trackLight!: (source: T.Vector3, plan: boolean) => void
  private props: Prop[] = []
  private caster = new T.Raycaster()
  private drag?: { id: number; prop: Prop; offset: T.Vector3; plane: T.Plane; moved: boolean }
  private paths = new T.Group()
  private layout!: Layout
  private project!: Project
  private studio = false
  private shots: Shot[] = []
  private transition?: { from: Lens; start: number; lift: number }
  private clock = 0
  private prevTime = 0
  private dirty = true
  private generation = 0
  private enabled = false
  private latest?: Float32Array
  private lastDraw = 0
  private fence?: WebGLSync
  private reduced = matchMedia('(prefers-reduced-motion: reduce)')
  private width = 0
  private height = 0
  private lines: T.Line[] = []
  mode: Mode = 'fixed'
  fixed = 0
  move = 0
  playing = false
  following = true
  rays = false
  selected: Edit = { kind: 'inst', index: 0 }
  listener!: CameraPose
  onListen: (a: CameraPose) => void = () => {}
  onSelect: (edit: Edit) => void = () => {}
  onMove: (edit: Edit, pos: XYZ, finished: boolean) => void = () => {}
  onWarning: (id: string) => void = () => {}

  constructor(private container: HTMLElement) {
    const r = this.renderer
    r.toneMapping = T.ACESFilmicToneMapping
    r.outputColorSpace = T.SRGBColorSpace
    r.shadowMap.enabled = true
    r.shadowMap.type = T.PCFSoftShadowMap
    r.shadowMap.autoUpdate = false
    r.setPixelRatio(Math.min(devicePixelRatio, 1.4))
    this.container.append(r.domElement)
    this.scene.background = new T.Color(0x100d0b)
    this.cinema = new Cinema(r, this.scene, this.camera)
    for (let i = 0; i < 7; i++) {
      const l = new T.Line(
        new T.BufferGeometry().setFromPoints(Array.from({ length: i ? 3 : 2 }, () => new T.Vector3())),
        new T.LineBasicMaterial({
          color: i ? 0xffc98a : 0xffe69c,
          transparent: true,
          opacity: i ? 0.36 : 0.94,
          depthTest: false,
          depthWrite: false,
        }),
      )
      l.frustumCulled = false
      l.renderOrder = 10
      this.lines.push(l)
      this.paths.add(l)
    }
    this.scene.add(this.paths)
    new ResizeObserver(() => this.resize()).observe(container)
    this.container.addEventListener('pointerdown', this.begin)
    this.container.addEventListener('pointermove', this.pointer)
    this.container.addEventListener('pointerup', this.end)
    this.container.addEventListener('pointercancel', this.end)
    this.animate(0)
  }

  get shotNames() {
    return this.shots.map((s) => s.name)
  }
  get size() {
    return this.project.rooms[this.layout.room]
  }
  private resize() {
    const w = this.container.clientWidth,
      h = this.container.clientHeight
    if (!w || !h) return
    this.width = w
    this.height = h
    this.renderer.setSize(w, h, false)
    this.cinema.resize(w, h)
    this.camera.aspect = w / h
    this.dirty = true
  }
  hide() {
    this.enabled = false
    this.generation++
    this.drag = undefined
  }

  async load(p: Project, l: Layout) {
    this.hide()
    const generation = this.generation
    this.resize()
    const room = p.rooms[l.room]
    const ref = (id: string) => (Object.hasOwn(p.visuals, id) ? p.visuals[id] : '')
    const studio = room.size[1] <= 4.5
    const base = studio ? 'pro_studio_v1' : 'golden_hall_v1'
    const exact = room.size.every((v, i) => v === (studio ? [6, 3.5, 8] : [19.1, 17.75, 48.9])[i])
    const warn = (id: string) => {
      if (this.generation === generation) this.onWarning(id)
    }
    const items = [...l.instruments, ...l.mics]
    const [hall, ...models] = await Promise.all([
      asset(ref(room.id) || (exact ? base : ''), () => simpleRoom(room), warn),
      ...items.map((a, i) => {
        const mic = i >= l.instruments.length
        return asset(ref(a.id) || (mic ? 'mic_xy_v1' : 'concert_harp_v1'), () => simpleObject(mic), warn)
      }),
    ])
    if (generation !== this.generation) return false
    this.project = p
    this.layout = l
    this.studio = studio
    this.props.forEach((m) => m.marker.remove())
    dispose(this.group)
    this.group = new T.Group()
    this.scene.add(this.group)
    this.room = hall
    this.group.add(hall)
    hall.traverse((child) => {
      if (child instanceof T.Mesh) {
        child.receiveShadow = true
        child.castShadow = studio
          ? child.name.startsWith('Console') && !child.material.transparent
          : child.name.startsWith('Seats')
        if (
          !child.name.startsWith('Floor') &&
          !(child instanceof T.InstancedMesh) &&
          ['Lamp', 'Silver', 'Velvet', 'Ash', 'Screen', 'Amber', 'Glass', 'Ivory', 'Ice'].includes(
            child.material.name,
          )
        ) {
          child.layers.enable(1)
        }
      }
    })
    this.scene.environmentIntensity = studio ? 0.49 : 0.318
    this.renderer.toneMappingExposure = studio ? 1.014 : 1.064
    this.scene.fog = new T.FogExp2(studio ? 0x302925 : 0x302323, studio ? 0.021 : 0.013)
    const rig = illuminate(this.group, hall, studio, l.instruments[0].pos, exact)
    this.lights = rig.spots
    this.trackLight = rig.track
    this.paths.visible = false
    this.cinema.room(hall, studio)
    if (exact && hall.userData.asset === base && this.renderer.extensions.has('EXT_color_buffer_float')) {
      this.lights.add(varnish(studio))
    }
    this.props = models.map((model, i) => {
      const mic = i >= l.instruments.length
      const index = mic ? i - l.instruments.length : i
      const edit: Edit = { kind: mic ? 'mic' : 'inst', index }
      this.group.add(model)
      model.traverse((o) => {
        if (o instanceof T.Mesh) {
          o.castShadow = true
          o.receiveShadow = true
          o.layers.enable(1)
        }
      })
      const marker = document.createElement('button')
      marker.className = 'pin ' + edit.kind
      marker.dataset.id = items[i].id
      marker.textContent = items[i].id
      marker.title = '拖动 ' + items[i].id
      marker.hidden = true
      this.container.append(marker)
      return { edit, model, marker }
    })
    this.container.dataset.assets = [hall, ...models].map((o) => o.userData.asset || 'placeholder').join(' ')
    this.latest = undefined
    this.clock = 0
    this.transition = undefined
    this.mode = 'fixed'
    this.fixed = 0
    this.move = 0
    this.enabled = true
    this.update()
    this.expose(this.target())
    this.render()
    return true
  }

  private item(e: Edit) {
    return e.kind === 'mic' ? this.layout.mics[e.index] : this.layout.instruments[e.index]
  }
  private plan() {
    const [w, h, d] = this.size.size
    const across = this.camera.aspect >= 1
    const fov = 38
    const distance =
      (1.22 * Math.max(across ? w : d, (across ? d : w) / this.camera.aspect)) /
      2 /
      Math.tan((fov * Math.PI) / 360)
    const q = new T.Quaternion().setFromEuler(new T.Euler(-Math.PI / 2, 0, across ? Math.PI / 2 : 0, 'YXZ'))
    return { eye: new T.Vector3(0, distance + Math.min(2, h / 2), 0), rotation: q, fov }
  }
  private target(): Lens {
    if (this.mode === 'plan') return this.plan()
    const shot =
      this.mode === 'film'
        ? dolly(this.shots, this.move, this.clock, this.studio, this.size)
        : this.shots[this.fixed]
    const c = this.optics
    c.position.set(...shot.eye)
    c.lookAt(...shot.target)
    const fov = Math.min(86, shot.fov + Math.max(0, 1.45 - this.camera.aspect) * 35)
    return { eye: c.position.clone(), rotation: c.quaternion.clone(), fov }
  }
  private expose(lens: Lens) {
    const c = this.camera
    c.position.copy(lens.eye)
    c.quaternion.copy(lens.rotation)
    c.fov = lens.fov
    c.updateProjectionMatrix()
    c.updateMatrixWorld()
    if (this.mode !== 'plan') {
      const d = c.getWorldDirection(new T.Vector3())
      const pos = c.position.toArray() as XYZ
      const yaw = T.MathUtils.radToDeg(Math.atan2(d.x, -d.z))
      const pitch = T.MathUtils.radToDeg(Math.asin(T.MathUtils.clamp(d.y, -1, 1)))
      const old = this.listener
      this.listener = { pos, yaw, pitch }
      if (
        this.following &&
        (!old || yaw !== old.yaw || pitch !== old.pitch || pos.some((v, i) => v !== old.pos[i]))
      )
        this.onListen(this.listener)
    }
  }
  choose(mode: Mode, index: number) {
    const prev = this.mode
    this.mode = mode
    if (mode === 'fixed') this.fixed = index
    if (mode === 'film') {
      this.move = index
      this.clock = 0
    }
    // The overhead camera is outside the acoustic room. Freeze the last
    // physical listener while arranging, and never send this view to DSP.
    if (prev === 'plan' || mode === 'plan' || this.reduced.matches) {
      this.transition = undefined
      this.expose(this.target())
    } else {
      const c = this.camera
      // A reverse angle can put the harp directly across the camera track.
      // Rise over it, keeping zero vertical velocity at both endpoints.
      const source = this.props[0].model.position
      const line = new T.Line3(c.position, this.target().eye)
      const nearest = line.closestPointToPoint(source, true, new T.Vector3())
      const lift = nearest.distanceTo(source) < 1.05 ? Math.min(1.9, this.size.size[1] * 0.25) : 0
      this.transition = {
        from: { eye: c.position.clone(), rotation: c.quaternion.clone(), fov: c.fov },
        start: performance.now(),
        lift,
      }
    }
    this.update()
  }
  replaceLayout(l: Layout) {
    this.layout = l
    this.update()
  }
  update() {
    if (!this.enabled) return
    const plan = this.mode === 'plan'
    this.room.children.forEach((o) => (o.visible = !plan || o.name.startsWith('Floor_')))
    this.lights.children.forEach((o) => {
      if (o instanceof T.Mesh || o instanceof T.Points) o.visible = !plan
      if (o instanceof T.HemisphereLight) o.intensity = plan ? 1.45 : this.studio ? 0.38 : 0.34
    })
    this.shots = angles(this.size, this.studio, this.layout.instruments[0].pos)
    this.paths.visible = this.rays
    for (const m of this.props) {
      const obj = this.item(m.edit)
      const mic = m.edit.kind === 'mic'
      m.model.visible = !mic || plan || (!this.following && m.edit.index === this.layout.mic)
      m.marker.hidden = !plan
      m.marker.classList.toggle(
        'chosen',
        m.edit.kind === this.selected.kind && m.edit.index === this.selected.index,
      )
      m.model.position.set(...obj.pos)
      if (mic) fitStand(m.model, this.room.userData.asset === 'golden_hall_v1')
      m.model.rotation.set(
        T.MathUtils.degToRad(obj.rot[1]),
        (mic ? 0 : Math.PI) - T.MathUtils.degToRad(obj.rot[0]),
        T.MathUtils.degToRad(obj.rot[2]),
        'YXZ',
      )
    }
    this.renderer.shadowMap.needsUpdate = true
    this.dirty = true
  }
  meters(packet: Float32Array) {
    this.latest = packet
    const now = performance.now()
    if (now - this.lastDraw < 32) return
    if (this.rays) this.dirty = true
    for (const m of this.props) {
      const a = this.item(m.edit)
      if (!a.animated) continue
      if (m.edit.kind === 'mic' && (this.following || m.edit.index !== this.layout.mic)) continue
      const k = 24 + (m.edit.kind === 'mic' ? 3 : m.edit.index * 24)
      m.model.position.fromArray(packet, k)
      if (m.edit.kind === 'mic') fitStand(m.model, this.room.userData.asset === 'golden_hall_v1')
      this.renderer.shadowMap.needsUpdate = true
      this.dirty = true
    }
  }
  private surface(e: PointerEvent) {
    const rect = this.container.getBoundingClientRect()
    const p = new T.Vector2(
      ((e.clientX - rect.left) / this.width) * 2 - 1,
      1 - ((e.clientY - rect.top) / this.height) * 2,
    )
    this.caster.setFromCamera(p, this.camera)
    return this.caster.ray
  }
  private begin = (e: PointerEvent) => {
    if (this.mode !== 'plan' || e.button !== 0 || this.drag) return
    const ray = this.surface(e)
    let prop = this.props.find((m) => m.marker === e.target)
    if (!prop) {
      const hit = this.caster.intersectObjects(this.props.map((m) => m.model))[0]
      if (hit) prop = this.props.find((m) => m.model.getObjectById(hit.object.id))
    }
    if (!prop) return
    e.preventDefault()
    const v = prop.model.position
    const plane = new T.Plane(new T.Vector3(0, 1, 0), -v.y)
    this.drag = {
      id: e.pointerId,
      prop,
      plane,
      moved: false,
      offset: v.clone().sub(ray.intersectPlane(plane, new T.Vector3())!),
    }
    this.container.setPointerCapture(e.pointerId)
    this.onSelect(prop.edit)
  }
  private pointer = (e: PointerEvent) => {
    const drag = this.drag
    if (!drag || drag.id !== e.pointerId) return
    const point = this.surface(e).intersectPlane(drag.plane, new T.Vector3())
    if (!point) return
    point.add(drag.offset)
    point.y = drag.prop.model.position.y
    drag.moved = true
    this.onMove(drag.prop.edit, point.toArray() as XYZ, false)
  }
  private end = (e: PointerEvent) => {
    if (this.drag?.id !== e.pointerId) return
    const {
      prop: { edit },
      moved,
    } = this.drag
    this.drag = undefined
    if (moved) this.onMove(edit, this.item(edit).pos, true)
  }
  private render() {
    this.lastDraw = performance.now()
    this.trackLight(this.props[0].model.position, this.mode === 'plan')
    if (this.mode === 'plan') {
      for (const [i, m] of this.props.entries()) {
        const v = m.model.position.clone().project(this.camera)
        m.marker.style.left = (v.x + 1) * 50 + '%'
        m.marker.style.top = (1 - v.y) * 50 + '%'
        m.marker.classList.toggle('below', i % 2 === 1)
      }
    }
    if (this.rays) {
      const src = this.selected.kind === 'inst' ? this.selected.index : 0
      const source = this.layout.instruments[src].pos
      const pos = this.following ? this.listener.pos : this.layout.mics[this.layout.mic].pos
      const vector = (i: number) => {
        const n = 24 + src * 24 + 3 * i
        if (this.latest) return new T.Vector3().fromArray(this.latest, n)
        if (i < 2) return new T.Vector3(...(i === 0 ? source : pos))
        const axis = (i - 2) >> 1
        const face = this.size.size[axis] * ((i % 2) - (axis === 1 ? 0 : 0.5))
        const image = [...source] as XYZ
        image[axis] = 2 * face - source[axis]
        return new T.Vector3(...pos).lerp(
          new T.Vector3(...image),
          (face - pos[axis]) / (image[axis] - pos[axis]),
        )
      }
      this.lines.forEach((line, i) =>
        line.geometry.setFromPoints(i ? [vector(0), vector(i + 1), vector(1)] : [vector(0), vector(1)]),
      )
    }
    this.cinema.render(this.mode === 'plan')
    const gl = this.renderer.getContext() as WebGL2RenderingContext
    if (this.fence) gl.deleteSync(this.fence)
    this.fence = gl.fenceSync(gl.SYNC_GPU_COMMANDS_COMPLETE, 0) ?? undefined
    gl.flush()
    this.dirty = false
  }
  private animate = (now: number) => {
    requestAnimationFrame(this.animate)
    const delta = Math.min(0.5, (now - this.prevTime) / 1000)
    this.prevTime = now
    if (!this.enabled || document.hidden) return
    const moving = this.mode === 'film' && this.playing
    if (!this.dirty && !this.transition && !moving) return
    if (moving) this.clock += delta
    const lens = this.target()
    if (this.transition) {
      const { from, start, lift } = this.transition
      const u = T.MathUtils.smootherstep(now - start, 0, 1500)
      lens.eye.lerpVectors(from.eye, lens.eye, u)
      lens.eye.y = Math.min(this.size.size[1] * 0.97, lens.eye.y + 4 * lift * u * (1 - u))
      lens.rotation = from.rotation.clone().slerp(lens.rotation, u)
      lens.fov = T.MathUtils.lerp(from.fov, lens.fov, u)
      if (u >= 1) this.transition = undefined
    }
    this.expose(lens)
    // Keep updating the receiver while a slow GPU finishes its last frame.
    // Retain the final pose even if the transition ends before the fence.
    this.dirty = true
    if (this.fence) {
      const gl = this.renderer.getContext() as WebGL2RenderingContext
      if (gl.clientWaitSync(this.fence, 0, 0) === gl.TIMEOUT_EXPIRED) return
      gl.deleteSync(this.fence)
      this.fence = undefined
    }
    this.render()
  }
}
