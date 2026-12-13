import './style.css'
import { icon, icons } from './icons'
import {
  $,
  initLibrary,
  options,
  updateLibrary,
  cancelLoad,
  save,
  copy,
  download,
  toast,
  type Entry,
} from './library'
import { AudioHost, compile } from './audio/host'
import { Theatre } from './scene'
import { moves, type Mode } from './cameras'
import { patchLine, type Edit, type Layout, type Project, type XYZ } from './project'

const audio = new AudioHost()
const select = (id: string) => $<HTMLSelectElement>(id)
const text = $<HTMLTextAreaElement>('text')
const click = (id: string, fn: () => void) => ($(id).onclick = fn)
const pressed = (id: string, v: boolean) => $(id).setAttribute('aria-pressed', String(v))
const time = (seconds: number) =>
  [Math.floor(seconds / 60), Math.floor(seconds % 60)].map((n) => String(n).padStart(2, '0')).join(':')
let theatre: Theatre
let current: Entry, project: Project, layout: Layout
let ready = false,
  loop = true,
  editing = false,
  changed = false,
  blind = false
let selected: Edit = { kind: 'inst', index: 0 }
let snapshots: { source: string; layout: Layout; following: boolean }[] = []
let order = [0, 1]
let job = 0
const subject = () =>
  selected.kind === 'mic' ? layout.mics[selected.index] : layout.instruments[selected.index]
const describe = (e: unknown) => (e instanceof Error ? e.message : String(e))
const labels: Record<string, string> = { near: '近场', mid: '中场', far: '远场' }
const status = (playing: boolean) => {
  theatre.playing = playing
  $('play').innerHTML = icon(playing ? 'pause' : 'play')
  $('play').setAttribute('aria-label', playing ? '暂停' : '播放')
}
function listen() {
  const { pos, yaw, pitch } = theatre.listener
  if (theatre.following) audio.follow(layout.room, pos, yaw, pitch, true)
  else audio.select(layout.room, layout.mic)
  select('listen').value = theatre.following ? 'follow' : String(layout.mic)
}
function progress(frame: number) {
  $('elapsed').textContent = time(Math.min(frame, project.score) / project.rate)
  $('track').style.setProperty('--p', Math.min(100, (100 * frame) / project.score) + '%')
}
audio.onMeter = (packet) => {
  if (!ready) return
  progress(packet[4])
  if (theatre.playing && !packet[5] && packet[4] >= project.frames - 1) status(false)
  theatre.meters(packet)
  const db = (v: number) => (v < 1e-5 ? '−∞' : (20 * Math.log10(v)).toFixed(1))
  $('levels').textContent =
    'L ' + db(packet[0]) + '  R ' + db(packet[1]) + ' dBFS · 异常 ' + packet[6] + ' · 削波 ' + packet[7]
  const xyz = packet.subarray(27, 30)
  $('pose').textContent =
    '听音位 ' + Array.from(xyz, (x) => (Math.abs(x) < 0.005 ? 0 : x).toFixed(2)).join(' / ') + ' m'
}
audio.onError = (err) => {
  status(false)
  toast(err.message)
}
async function sound(note = false) {
  if (!ready) return
  const ticket = job
  try {
    await audio.start(project, layout)
    if (ticket !== job || !audio.ready) return
    listen()
    if (note) audio.trigger(selected.kind === 'inst' ? selected.index : 0)
    else {
      status(!theatre.playing)
      audio.transport(theatre.playing ? 1 : 0, loop)
    }
  } catch (e) {
    toast(describe(e))
  }
}

function setView(mode: Mode, i = 0) {
  const s = select('angle')
  const names = mode === 'film' ? moves : theatre.shotNames
  s.replaceChildren(...names.map((name, n) => new Option(name, String(n))))
  s.value = String(i)
  select('mode').value = mode
  $('lens').querySelector('svg')!.outerHTML = icon(
    mode === 'plan' ? 'grid' : mode === 'film' ? 'film' : 'camera',
  )
  $('choose').hidden = mode === 'plan'
  $('plan-tip').hidden = mode !== 'plan'
  theatre.choose(mode, i)
}
function selectObject(e: Edit) {
  selected = e
  theatre.selected = e
  select('object').value = e.kind + e.index
  if (e.kind === 'mic') {
    layout.mic = e.index
    theatre.following = false
    listen()
  }
  theatre.update()
  fields()
}
function numbers() {
  $('numbers').textContent = text.value
    .split('\n')
    .map((_, n) => n + 1)
    .join('\n')
  $('numbers').scrollTop = text.scrollTop
}
function sync() {
  text.value = current.source
  text.scrollTop = 0
  text.setSelectionRange(0, 0)
  editing = false
  changed = false
  numbers()
  $('diagnostic').className = ''
  $('diagnostic').textContent = 'Ctrl + Enter 应用 · 修改示范项目会自动另存副本'
}
function commit(source: string) {
  if (source === current.source) return
  const old = current
  current = save(current, source)
  if (old !== current) {
    updateLibrary(current)
    toast('已保存为「' + current.title + '」')
  }
  if (editing) {
    changed = true
    $('diagnostic').textContent = '场景已改变。撤销可读回最新场景，应用会覆盖场景。'
  } else sync()
}
function range(axis: number) {
  const size = Math.min(...project.rooms.map((r) => r.size[axis]))
  const limit = Math.floor((size / (axis === 1 ? 1 : 2) - 0.001) * 100) / 100
  return [axis === 1 ? 0.01 : -limit, limit]
}
function move(e: Edit, p: XYZ, finished: boolean) {
  const a = e.kind === 'mic' ? layout.mics[e.index] : layout.instruments[e.index]
  const pos = p.map((v, i) => {
    if (v === a.pos[i]) return v
    const [lo, hi] = range(i)
    return +Math.min(hi, Math.max(lo, v)).toFixed(2)
  }) as XYZ
  if (!finished && a.pos.every((v, i) => pos[i] === v)) return
  if (!finished) {
    a.pos = pos
    audio.pose(e.kind === 'mic' ? 1 : 0, e.index, a)
    theatre.update()
    if (!$('drawer').hidden) fields()
    return
  }
  if (a.animated) toast('手动定位将替换此对象的运动轨迹')
  const source = patchLine(
    current.source,
    e.kind,
    a.id,
    { pos: a.pos.join(','), rot: a.rot.join(',') },
    a.animated,
  )
  a.animated = false
  commit(source)
  theatre.update()
}

function fields() {
  const a = subject()
  const rows: HTMLElement[] = []
  function add(label: string, value: number, lo: number, hi: number, step: number, set: (v: number) => void) {
    const el = document.createElement('label')
    el.className = 'row'
    const input = document.createElement('input')
    Object.assign(input, { type: 'number', min: lo, max: hi, step, value: +value.toFixed(3) })
    input.onchange = () => {
      const v = input.valueAsNumber
      if (Number.isFinite(v)) set(Math.max(lo, Math.min(hi, v)))
      fields()
    }
    el.append(label, input)
    rows.push(el)
  }
  a.pos.forEach((v, i) => {
    const [lo, hi] = range(i)
    add(['横向 X · m', '高度 Y · m', '纵向 Z · m'][i], v, lo, hi, 0.05, (n) => {
      const p = [...a.pos] as XYZ
      p[i] = n
      move(selected, p, false)
      move(selected, p, true)
    })
  })
  add('偏航 · °', a.rot[0], -360, 360, 1, (v) => {
    a.rot[0] = v
    audio.pose(selected.kind === 'mic' ? 1 : 0, selected.index, a)
    move(selected, a.pos, true)
  })
  if (selected.kind === 'inst' && (layout.instruments[selected.index].model ?? 'pluck') === 'pluck') {
    const inst = layout.instruments[selected.index]
    for (const [name, key, min, max, step] of [
      ['拨弦位置', 'pick', 0.02, 0.98, 0.01],
      ['衰减 · s', 'decay_s', 0.05, 20, 0.05],
      ['阻尼', 'damp', 0, 0.49, 0.01],
      ['增益 · dB', 'gain_db', -60, 6, 0.5],
    ] as const)
      add(name, inst[key], min, max, step, (v) => {
        inst[key] = v
        audio.pluck(selected.index, inst)
        commit(patchLine(current.source, 'inst', inst.id, { [key]: String(v) }))
      })
  }
  $('params').replaceChildren(...rows)
}
function snap() {
  return { source: current.source, layout: structuredClone(layout), following: theatre.following }
}
async function recall(slot: number) {
  const snapshot = snapshots[order[slot]]
  const room = layout.room
  layout = structuredClone(snapshot.layout)
  theatre.following = snapshot.following
  commit(snapshot.source)
  audio.sync(layout)
  if (room !== layout.room) {
    if (!(await theatre.load(project, layout))) return
    setView('fixed')
  } else theatre.replaceLayout(layout)
  listen()
  select('rooms').value = String(layout.room)
  selectObject({ kind: 'inst', index: 0 })
  pressed('a', slot === 0)
  pressed('b', slot === 1)
}
function compare(on: boolean) {
  blind = on
  $('compare').hidden = !on
  $('player').classList.toggle('blind', on)
  $('drawer').hidden = true
  if (on) {
    order = crypto.getRandomValues(new Uint8Array(1))[0] % 2 ? [1, 0] : [0, 1]
    void recall(0)
  } else toast('盲听 A = 快照 ' + (order[0] ? 'B' : 'A') + '　·　盲听 B = 快照 ' + (order[1] ? 'B' : 'A'))
}
async function open(entry: Entry, p: Project, resume = false) {
  const ticket = ++job
  ready = false
  audio.close()
  current = entry
  project = p
  layout = structuredClone(p.initial)
  $('hub').hidden = true
  $('player').hidden = false
  $('player').classList.remove('clean', 'blind')
  blind = false
  $('compare').hidden = true
  $('drawer').hidden = true
  $('loading').hidden = false
  document.body.classList.add('inside')
  try {
    if (!theatre) {
      theatre = new Theatre($('stage'))
      theatre.onListen = ({ pos, yaw, pitch }) => audio.follow(layout.room, pos, yaw, pitch)
      theatre.onSelect = selectObject
      theatre.onMove = move
      theatre.onWarning = (id) => toast('未找到 ' + id + '，使用替代模型')
    }
    theatre.following = true
    theatre.rays = false
    status(false)
    if (!(await theatre.load(p, layout)) || ticket !== job) return
    updateLibrary(entry)
    setView('fixed')
    select('listen').replaceChildren(
      new Option('跟随镜头', 'follow'),
      ...layout.mics.map((m, i) => new Option((labels[m.id] || '机位') + ' · ' + m.id, String(i))),
    )
    select('rooms').replaceChildren(
      ...p.rooms.map((r, i) => new Option(r.id + ' · T60 ' + r.t60.toFixed(2) + ' s', String(i))),
    )
    select('object').replaceChildren(
      ...layout.instruments.map((o, i) => new Option('乐器 · ' + o.id, 'inst' + i)),
      ...layout.mics.map((o, i) => new Option('机位 · ' + o.id, 'mic' + i)),
    )
    $('total').textContent = time(project.score / project.rate)
    progress(0)
    selectObject({ kind: 'inst', index: 0 })
    $('pose').textContent = '开始播放后显示听音坐标'
    $('levels').textContent = ''
    snapshots = [snap(), snap()]
    snapshots[1].following = false
    snapshots[1].layout.mic = 0
    pressed('rays', false)
    sync()
    ready = true
    $('loading').hidden = true
    document.title = entry.title + ' · G-Hall'
    if (resume) await sound()
  } catch (e) {
    home()
    toast('现场加载失败 · ' + describe(e))
  }
}
function home() {
  job++
  cancelLoad()
  ready = false
  theatre?.hide()
  audio.close()
  document.title = 'G-Hall · 项目大厅'
  document.body.classList.remove('inside')
  $('player').hidden = true
  $('hub').hidden = false
  $('menu').hidden = true
  updateLibrary()
}
async function apply() {
  if (!ready) return
  const src = text.value,
    ticket = job
  if (changed && !$('diagnostic').classList.contains('confirm')) {
    $('diagnostic').className = 'confirm'
    $('diagnostic').textContent = '再次应用将覆盖场景刚才的变更'
    return
  }
  try {
    const p = await compile(src)
    if (ticket !== job || src !== text.value) return
    editing = false
    commit(src)
    await open(current, p, theatre.playing)
  } catch (e) {
    if (ticket !== job) return
    const line = describe(e)
    $('diagnostic').textContent = line
    $('diagnostic').className = 'error'
    const m = /^(\d+):(\d+)/.exec(line)
    if (m) {
      const rows = src.split('\n'),
        i = Number(m[1]) - 1
      const at =
        rows.slice(0, i).reduce((n, s) => n + s.length + 1, 0) +
        Array.from(rows[i] || '')
          .slice(0, Number(m[2]) - 1)
          .join('').length
      text.focus()
      text.setSelectionRange(at, at + 1)
      text.scrollTop = Math.max(0, i * 22 - 60)
    }
  }
}

icons()
initLibrary(open)
click('home', home)
click('play', () => void sound())
click('pluck', () => void sound(true))
click('loop', () => {
  loop = !loop
  pressed('loop', loop)
  audio.transport(theatre.playing ? 1 : 0, loop)
})
click('rays', () => {
  theatre.rays = !theatre.rays
  pressed('rays', theatre.rays)
  theatre.update()
})
click('clean', () => {
  $('toast').hidden = true
  $('player').classList.add('clean')
})
click('code', () => {
  $('drawer').hidden = !$('drawer').hidden
  numbers()
})
click('close', () => ($('drawer').hidden = true))
click('more', () => options($('more'), current, true))
click('copy', () => void copy(current.source))
click('export', () => download(current))
click('apply', () => void apply())
click('revert', sync)
click('blind', () => compare(true))
click('answer', () => compare(false))
for (const [i, name] of ['a', 'b'].entries()) {
  click('store-' + name, () => {
    snapshots[i] = snap()
    toast('已保存快照 ' + name.toUpperCase())
  })
  click(name, () => void recall(i))
}
select('mode').onchange = () => setView(select('mode').value as Mode)
select('angle').onchange = () => setView(theatre.mode, +select('angle').value)
select('listen').onchange = () => {
  const mic = select('listen').value
  theatre.following = mic === 'follow'
  if (!theatre.following) layout.mic = Number(mic)
  listen()
  theatre.update()
}
select('rooms').onchange = async () => {
  layout.room = +select('rooms').value
  if (!(await theatre.load(project, layout))) return
  setView('fixed')
  listen()
}
select('object').onchange = () => {
  const v = select('object').value
  selectObject({ kind: v.startsWith('inst') ? 'inst' : 'mic', index: Number(v.replace(/\D/g, '')) })
}
text.oninput = () => {
  editing = true
  numbers()
  $('diagnostic').className = ''
  $('diagnostic').textContent = '未应用 · 试听和导出保留当前版本'
}
text.onscroll = () => ($('numbers').scrollTop = text.scrollTop)
document.addEventListener('keydown', (e) => {
  if (!ready || $<HTMLDialogElement>('dialog').open || e.repeat) return
  if (e.key === 'Escape') {
    if (blind) compare(false)
    $('player').classList.remove('clean')
    $('drawer').hidden = true
    return
  }
  if (e.target === text && e.ctrlKey && e.key === 'Enter') {
    e.preventDefault()
    void apply()
    return
  }
  if (
    e.ctrlKey ||
    e.metaKey ||
    e.altKey ||
    e.target instanceof HTMLInputElement ||
    e.target instanceof HTMLTextAreaElement
  )
    return
  if (e.code === 'KeyH') {
    $('menu').hidden = true
    $('toast').hidden = true
    $('drawer').hidden = true
    $('player').classList.toggle('clean')
  }
  if (e.code === 'Space') {
    e.preventDefault()
    void sound()
  }
  if (e.code === 'KeyF' && !blind) void sound(true)
  if (e.code === 'KeyA' || e.code === 'KeyB') void recall(e.code === 'KeyA' ? 0 : 1)
})
