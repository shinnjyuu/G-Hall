import * as T from 'three'
import { EffectComposer } from 'three/examples/jsm/postprocessing/EffectComposer.js'
import { RenderPass } from 'three/examples/jsm/postprocessing/RenderPass.js'
import { UnrealBloomPass } from 'three/examples/jsm/postprocessing/UnrealBloomPass.js'
import { OutputPass } from 'three/examples/jsm/postprocessing/OutputPass.js'
import { ShaderPass } from 'three/examples/jsm/postprocessing/ShaderPass.js'
import { FXAAShader } from 'three/examples/jsm/shaders/FXAAShader.js'
import { Reflector } from 'three/examples/jsm/objects/Reflector.js'
import { dispose } from './models'
import type { XYZ } from './project'

// The single theatre owns both reflection probes and the post stack. Keep the
// render path linear through the bloom threshold. OutputPass applies ACES and
// sRGB once. FXAA works on display luminance, after the output transform.
export class Cinema {
  private probes = new Map<string, T.WebGLRenderTarget>()
  private composer?: EffectComposer
  private glow?: UnrealBloomPass
  private aa?: ShaderPass
  private temporary?: T.WebGLRenderTarget
  constructor(
    private renderer: T.WebGLRenderer,
    private scene: T.Scene,
    private camera: T.Camera,
  ) {
    if (
      !renderer.extensions.has('EXT_color_buffer_float') &&
      !renderer.extensions.has('EXT_color_buffer_half_float')
    )
      return
    const chain = (this.composer = new EffectComposer(renderer))
    chain.addPass(new RenderPass(scene, camera))
    chain.addPass((this.glow = new UnrealBloomPass(new T.Vector2(1, 1), 0.205, 0.38, 1.26)))
    const output = new OutputPass()
    chain.addPass(output)
    // Preserve subpixel harp strings. FXAA alone misses isolated thin lines.
    const gl = renderer.getContext() as WebGL2RenderingContext
    const supported: number[] = Array.from(
      gl.getInternalformatParameter(gl.RENDERBUFFER, gl.RGBA16F, gl.SAMPLES) ?? [],
    )
    const samples = supported.find((n) => n === 4) ?? supported.find((n) => n === 2)
    if (samples) {
      // RenderPass and UnrealBloomPass both use the read buffer. OutputPass
      // writes straight to the canvas. No second multisampled target needed.
      output.needsSwap = false
      chain.readBuffer.samples = samples
    } else chain.addPass((this.aa = new ShaderPass(FXAAShader)))
  }
  resize(w: number, h: number) {
    const ratio = this.renderer.getPixelRatio()
    this.composer?.setSize(w, h)
    this.aa?.uniforms.resolution.value.set(1 / (w * ratio), 1 / (h * ratio))
  }
  render(plan: boolean) {
    if (!this.composer || plan) {
      this.renderer.render(this.scene, this.camera)
    } else {
      this.composer.render()
    }
  }
  // Capture the lit room before adding movable props, so their previous
  // positions never appear in the metal. HDR bounce cards exist only in the
  // capture. They emulate soft fill panels just outside the camera's view.
  room(model: T.Group, studio: boolean) {
    const { scene, renderer } = this
    if (this.glow) {
      this.glow.strength = studio ? 0.129 : 0.19
      this.glow.threshold = studio ? 1.27 : 1.42
    }
    scene.environment = null
    this.temporary?.dispose()
    this.temporary = undefined
    if (!this.composer) return
    const key = model.userData.asset
    const hit = this.probes.get(key)
    if (hit) {
      scene.environment = hit.texture
      return
    }
    const pos = studio ? new T.Vector3(0.22, 1.52, 1.35) : new T.Vector3(0, 3.12, -12.94)
    const panels = new T.Group()
    const rect = (x: number, y: number, z: number, w: number, h: number, r: number, g: number, b: number) => {
      const card = new T.Mesh(
        new T.PlaneGeometry(w, h),
        new T.MeshBasicMaterial({ color: new T.Color(r, g, b) }),
      )
      card.position.set(x, y, z)
      card.lookAt(pos)
      panels.add(card)
    }
    if (studio) {
      rect(-2.55, 1.84, 0.71, 0.52, 1.91, 3.6, 2.52, 1.6)
      rect(1.45, 2.85, 0.14, 1.95, 0.21, 6.2, 4.9, 3.3)
      rect(-0.76, 2.61, 3.51, 1.49, 0.64, 1.68, 1.91, 2.56)
      rect(2.61, 1.86, 1.7, 0.26, 2.11, 3.5, 2.09, 1.51)
      for (const x of [-2.11, -0.73, 0.73, 2.11]) rect(x, 3.1, -2.81, 0.29, 0.16, 12, 8.4, 5.3)
    } else {
      for (const s of [-1, 1]) {
        rect(7.17 * s, 7.12, -16.8, 1.18, 7.2, 4.32, 2.82, 1.48)
        rect(6.59 * s, 4.5, -9, 1.3, 5.9, 1.87, 1.94, 2.47)
        rect(3.19 * s, 9.69, -13.6, 2.34, 1.79, 10.7, 7.18, 4.11)
        rect(8 * s, 5.88, -20.1, 0.54, 8.8, 4.26, 2.4, 1.23)
        for (let j = 0; j < 6; j++) rect(s * 7.04, 4.96, -11 + 3.35 * j, 0.53, 0.48, 6.4, 3.65, 1.98)
      }
      rect(-2.98, 3.62, -6.9, 2.88, 3.4, 1.73, 1.21, 0.93)
      rect(0, 14.9, -5.55, 8.3, 2.1, 3.22, 2.16, 1.14)
    }
    scene.add(panels)
    const pmrem = new T.PMREMGenerator(renderer)
    const shadows = renderer.shadowMap.enabled
    renderer.shadowMap.enabled = false
    try {
      const probe = pmrem.fromScene(scene, 0.008, 0.075, 76, { position: pos, size: 256 })
      if (key === 'pro_studio_v1' || key === 'golden_hall_v1') this.probes.set(key, probe)
      else this.temporary = probe
      scene.environment = probe.texture
    } finally {
      renderer.shadowMap.enabled = shadows
      pmrem.dispose()
      dispose(panels)
    }
  }
}

// A low-resolution, mip-filtered reflection supplements the room probe.
// Layer 1 is intentionally sparse: no floor, audience, haze or recursive
// reflections. Every prop keeps its actual perspective and moving silhouette.
export function varnish(studio: boolean) {
  const size = studio ? [5.96, 7.96] : [18.82, 12.77]
  const surface = new Reflector(new T.PlaneGeometry(size[0], size[1]), {
    textureWidth: 512,
    textureHeight: 288,
    multisample: 0,
    shader: {
      name: 'Varnish',
      uniforms: { color: { value: null }, tDiffuse: { value: null }, textureMatrix: { value: null } },
      vertexShader: `
        uniform mat4 textureMatrix;
        varying vec4 projected;
        varying float facing;
        void main(){
          projected=textureMatrix*vec4(position,1.);
          vec4 eye=modelViewMatrix*vec4(position,1.);
          facing=abs(dot(normalize(-eye.xyz),normalMatrix*normal));
          gl_Position=projectionMatrix*eye;
        }`,
      fragmentShader: `
        uniform sampler2D tDiffuse;
        varying vec4 projected;
        varying float facing;
        void main(){
          vec2 st=projected.xy/projected.w;
          vec3 light=textureLod(tDiffuse,st,2.1).rgb*.55
                    +textureLod(tDiffuse,st,3.62).rgb*.45;
          float edge=smoothstep(0.,.07,min(min(st.x,1.-st.x),min(st.y,1.-st.y)));
          float fresnel=.068+.16*pow(1.-clamp(facing,0.,1.),4.);
          gl_FragColor=vec4(min(light,vec3(2.3)),edge*fresnel);
        }`,
    },
  })
  surface.camera.layers.set(1)
  surface.rotation.x = -Math.PI / 2
  surface.position.set(0, studio ? 0.002 : 0.646, studio ? 0 : -17.94)
  const rt = surface.getRenderTarget()
  rt.texture.generateMipmaps = true
  rt.texture.minFilter = T.LinearMipmapLinearFilter
  surface.geometry.addEventListener('dispose', () => rt.dispose())
  const m = surface.material as T.ShaderMaterial
  m.transparent = true
  m.depthWrite = false
  surface.renderOrder = -2
  return surface
}

// Approximate the column of airborne dust along a ray through a truncated
// light cone. The radial envelope goes to zero at grazing incidence. No
// depth writes or screen sprites, so architecture can occlude each beam.
function beam(from: XYZ, to: XYZ, aperture: number, radius: number, intensity: number) {
  const a = new T.Vector3(...from),
    b = new T.Vector3(...to)
  const material = new T.ShaderMaterial({
    transparent: true,
    depthWrite: false,
    blending: T.AdditiveBlending,
    uniforms: { density: { value: intensity } },
    vertexShader: `
      varying float incidence;
      varying vec2 st;
      void main(){
        vec4 v=modelViewMatrix*vec4(position,1.);
        incidence=abs(dot(normalize(normalMatrix*normal),normalize(-v.xyz)));
        st=uv;
        gl_Position=projectionMatrix*v;
      }`,
    fragmentShader: `
      uniform float density;
      varying float incidence;
      varying vec2 st;
      void main(){
        float s=st.y;
        float edge=smoothstep(.02,.93,incidence);
        float falloff=smoothstep(0.,.38,s)*(.14+.86*s*s)*(1.-smoothstep(.947,1.,s));
        gl_FragColor=vec4(1.,.705,.387,density*edge*falloff);
      }`,
  })
  const cone = new T.Mesh(new T.CylinderGeometry(aperture, radius, a.distanceTo(b), 52, 1, true), material)
  cone.position.lerpVectors(a, b, 0.5)
  cone.quaternion.setFromUnitVectors(new T.Vector3(0, 1, 0), a.sub(b).normalize())
  return cone
}

function contact(w: number, d: number, strength: number) {
  const mat = new T.ShaderMaterial({
    transparent: true,
    depthWrite: false,
    polygonOffset: true,
    polygonOffsetFactor: -1,
    uniforms: { strength: { value: strength } },
    vertexShader:
      'varying vec2 st;void main(){st=uv*2.-1.;gl_Position=projectionMatrix*modelViewMatrix*vec4(position,1.);}',
    fragmentShader: `varying vec2 st;uniform float strength;
      void main(){float r=dot(st,st);
      gl_FragColor=vec4(.007,.004,.002,strength*(.53*exp(-4.3*r)+.47*exp(-14.*r))*(1.-smoothstep(.66,1.,r)));}`,
  })
  const mesh = new T.Mesh(new T.PlaneGeometry(w, d), mat)
  mesh.rotation.x = -Math.PI / 2
  return mesh
}

export function illuminate(g: T.Group, room: T.Group, studio: boolean, source: XYZ, standard: boolean) {
  const spots = new T.Group()
  const foot = contact(2.74, 1.52, 0.88)
  g.add(spots)
  spots.add(foot)
  const hall = room.userData.asset === 'golden_hall_v1'
  if (hall) houseLights(room, spots)
  const ambient = new T.HemisphereLight(0xffe6cd, 0x94665f, studio ? 0.318 : 0.283)
  spots.add(ambient)
  function spot(a: XYZ, b: XYZ, c: number, power: number, angle: number, penumbra: number, shadow = false) {
    const light = new T.SpotLight(c, power, 0, angle, penumbra, 2)
    light.position.set(...a)
    light.target.position.set(...b)
    if (shadow) {
      light.castShadow = true
      light.shadow.mapSize.setScalar(1536)
      light.shadow.bias = studio ? -0.00016 : -0.000068
      light.shadow.normalBias = studio ? 0.0028 : 0.0056
      light.shadow.camera.near = studio ? 0.32 : 1
      light.shadow.camera.far = studio ? 9 : 23
    }
    spots.add(light, light.target)
    return light
  }
  let focus: (p: T.Vector3, plan: boolean) => void
  if (studio) {
    for (const x of [-2.11, -0.73, 0.73, 2.11]) {
      const side = Math.abs(x) > 1
      const p: XYZ = [x, 3.14, -2.81],
        t: XYZ = [x, side ? 2.03 : 1.91, side ? -3.47 : -3.86]
      spot(p, t, 0xffedd9, side ? 5.9 : 5.65, side ? 0.714 : 0.737, 0.97)
      spots.add(beam(p, t, 0.035, 0.68, 0.028))
    }
    spot([-0.94, 3.14, 0.66], [0, 0.72, -0.34], 0xffe5c8, 10.86, 1.04, 0.91, true)
    const key = spot([0.71, 3.14, 2.81], source, 0xffd4a5, 12.55, 0.807, 0.85)
    focus = (p) => key.target.position.copy(p)
    const fill = new T.PointLight(0xb4d1ff, 1.65, 5.7, 2)
    fill.position.set(-1.73, 2.31, 0.91)
    spots.add(fill)
    if (standard) {
      const desk = contact(6.1, 3.11, 0.91)
      desk.position.set(0, 0.004, -0.23)
      spots.add(desk)
    }
  } else {
    const [x, y, z] = source
    const a: XYZ = [x - 3.15, y + 7.8, z + 2.5],
      b: XYZ = [x + 3.89, y + 8.5, z - 0.68]
    const rig = new T.Group()
    const key = spot(a, source, 0xffe6c9, 405, 0.46, 0.78, true)
    const rim = spot(b, source, 0xffd7ad, 269, 0.38, 0.87)
    rig.add(
      key,
      key.target,
      rim,
      rim.target,
      beam(a, [x, y - 1.15, z], 0.1, 3.29, 0.069),
      beam(b, [x, y - 1.15, z], 0.08, 3.04, 0.052),
    )
    spots.add(rig)
    focus = (p, plan) => {
      rig.position.set(p.x - x, p.y - y, p.z - z)
      for (const obj of rig.children) if (obj instanceof T.Mesh) obj.visible = !plan
    }
    if (standard) {
      for (const s of [-1, 1]) {
        spot([s * 3.34, 2, -18.94], [s * 3.27, 8.6, -23.3], 0xffcc88, 228, 0.676, 0.91)
        const light = new T.PointLight(0xffb775, 45, 15, 2)
        light.position.set(s * 5.07, 7, -9.6)
        spots.add(light)
      }
      for (const z of [-9, 2, 13]) spots.add(beam([0, 11.2, z], [0, 1.4, z], 0.74, 4.65, 0.021))
      spot([0, 14, -3], [0, 0, 3], 0xffceac, 157, 0.95, 0.94, true)
      // Keep the end of the stalls and the side aisles in shadow.
      for (const s of [-1, 1]) {
        const seats = contact(13.25, 50, 0.84)
        seats.position.set(s * 3.85, 0.005, 2.55)
        spots.add(seats)
      }
    }
  }
  spots.traverse((o) => {
    if (o instanceof T.Light) o.layers.enable(1)
  })
  return {
    spots,
    track: (p: T.Vector3, plan: boolean) => {
      focus(p, plan)
      const ground = hall && p.z < -11.455 ? 0.645 : 0
      foot.position.set(p.x - 0.07, ground + 0.006, p.z)
      foot.visible = !plan && Math.abs(p.y - 1.2 - ground) < 0.25
    },
  }
}

// The emissive globes and bentwood seats are instanced, so their bounced
// light and base contact can each be drawn as a single batch as well.
function houseLights(room: T.Group, spots: T.Group) {
  const vertexShader = `varying vec2 st;void main(){
    st=uv*2.-1.;
    gl_Position=projectionMatrix*modelViewMatrix*instanceMatrix*vec4(position,1.);
  }`
  const bulbs: number[] = room.getObjectByName('LightRig')?.userData.globes ?? []
  const plate = new T.InstancedMesh(
    new T.PlaneGeometry(1.58, 1.94),
    new T.ShaderMaterial({
      transparent: true,
      depthWrite: false,
      blending: T.AdditiveBlending,
      vertexShader,
      fragmentShader: `varying vec2 st;void main(){
      float d=dot(st,st);
      gl_FragColor=vec4(1.,.44,.128,.102*exp(-5.9*d)+.043*exp(-13.*d));
    }`,
    }),
    bulbs.length / 4,
  )
  plate.count = 0
  for (let i = 0; i < bulbs.length; i += 4) {
    if (Math.abs(bulbs[i]) < 9) continue
    const side = Math.sign(bulbs[i])
    const pose = new T.Matrix4().makeRotationY((-side * Math.PI) / 2)
    pose.setPosition(9.329 * side, bulbs[i + 1], bulbs[i + 2])
    plate.setMatrixAt(plate.count++, pose)
  }
  if (plate.count) spots.add(plate)
  const seat = room.getObjectByName('SeatsArray')?.children.find((c) => c instanceof T.InstancedMesh)
  if (!(seat instanceof T.InstancedMesh)) return
  const shade = new T.InstancedMesh(
    new T.PlaneGeometry(1.16, 1.42).rotateX(-Math.PI / 2),
    new T.ShaderMaterial({
      transparent: true,
      depthWrite: false,
      vertexShader,
      fragmentShader: `varying vec2 st;void main(){
      vec2 d=vec2(abs(st.x)-.46,st.y-.03);
      float legs=exp(-32.*d.x*d.x-5.*d.y*d.y);
      float a=.63*exp(-3.75*dot(st,st))+.53*legs;
      gl_FragColor=vec4(.002,.001,.001,a*(1.-smoothstep(.68,1.,dot(st,st))));
    }`,
    }),
    seat.count,
  )
  const m = new T.Matrix4()
  for (let i = 0; i < seat.count; i++) {
    seat.getMatrixAt(i, m)
    m.elements[13] += 0.007
    shade.setMatrixAt(i, m)
  }
  spots.add(shade)
}
