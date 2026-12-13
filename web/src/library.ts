import hall from '../../examples/recital.ghall?raw'
import studio from '../../examples/control_room.ghall?raw'
import { icon } from './icons'
import { compile } from './audio/host'
import type { Project } from './project'

export type Entry = { id: string; title: string; source: string; template?: string; updated: number }
export const demos: Entry[] = [
  { id: 'recital', title: '维也纳金色大厅 · 竖琴独奏', source: hall, template: 'hall', updated: 0 },
  { id: 'control', title: '专业录音棚 · 近场拾音', source: studio, template: 'studio', updated: 0 },
]
export const $ = <T extends HTMLElement = HTMLElement>(id: string) => document.getElementById(id) as T
const menu = $('menu')
const modal = $<HTMLDialogElement>('dialog')
const file = $<HTMLInputElement>('file')
let tid = 0
export function toast(text: string) {
  $('toast').textContent = text
  $('toast').hidden = false
  clearTimeout(tid)
  tid = window.setTimeout(() => ($('toast').hidden = true), 3600)
}
const key = 'g-hall.projects.v1'
function read(): Entry[] {
  try {
    const data = JSON.parse(localStorage.getItem(key) || '[]')
    if (Array.isArray(data))
      return data.filter(
        (x) =>
          x &&
          typeof x.id === 'string' &&
          typeof x.title === 'string' &&
          typeof x.source === 'string' &&
          !x.template,
      )
  } catch {
    toast('本地项目库不可用，请导出文件留存')
  }
  return []
}
const personal = read()
function persist() {
  try {
    localStorage.setItem(key, JSON.stringify(personal))
  } catch {
    toast('浏览器存储不可用，当前更改仅保留在本页。请导出项目。')
  }
}
export const all = () => [...demos, ...personal]
function unique(name: string) {
  let title = name
  for (let n = 2; all().some((a) => a.title === title); n++) title = name + ' ' + n
  return title
}
export function save(entry: Entry, source: string) {
  if (entry.template) return make(entry.title + ' · 我的版本', source)
  entry.source = source
  entry.updated = Date.now()
  persist()
  return entry
}
function make(name: string, source: string) {
  const entry = { id: crypto.randomUUID(), title: unique(name), source, updated: Date.now() }
  personal.unshift(entry)
  persist()
  return entry
}
export function download(entry: Entry) {
  const blob = new Blob([entry.source], { type: 'text/plain;charset=utf-8' })
  const a = document.createElement('a')
  a.href = URL.createObjectURL(blob)
  a.download = entry.title.replace(/[\\/:*?"<>|]/g, '_') + '.ghall'
  a.click()
  window.setTimeout(() => URL.revokeObjectURL(a.href), 1000)
}
export async function copy(source: string) {
  try {
    await navigator.clipboard.writeText(source)
    toast('已复制，可直接粘贴给 AI')
  } catch {
    const field = document.createElement('textarea')
    field.value = source
    field.readOnly = true
    dialog('复制源码', field, '完成', () => {})
    field.select()
  }
}
function dialog(title: string, content: HTMLElement, ok: string, submit: () => void) {
  $('dialog-title').textContent = title
  $('dialog-body').replaceChildren(content)
  $('confirm').textContent = ok
  $('dialog-form').onsubmit = (e) => {
    e.preventDefault()
    modal.close()
    submit()
  }
  modal.showModal()
}
function ask(entry?: Entry) {
  const wrap = document.createElement('div')
  wrap.innerHTML =
    '<label>项目名称<input required maxlength="80" autofocus placeholder="输入项目名称" pattern=".*\\S.*"></label>'
  const input = wrap.querySelector('input')!
  input.value = entry?.title ?? unique('我的音乐会')
  const select = document.createElement('select')
  if (!entry) {
    const label = document.createElement('label')
    label.textContent = '起始场景'
    select.append(...demos.map((d) => new Option(d.title, d.id)))
    label.append(select)
    wrap.append(label)
  }
  dialog(entry ? '重命名项目' : '新建项目', wrap, entry ? '保存' : '创建并进入', () => {
    if (entry) {
      entry.title = input.value.trim()
      persist()
      updateLibrary()
    } else void open(make(input.value.trim(), demos.find((d) => d.id === select.value)!.source))
  })
  input.select()
}
let onChoose: (e: Entry, p: Project) => Promise<void>
const switcher = $<HTMLSelectElement>('switch')
let serial = 0
export function cancelLoad() {
  serial++
}
async function open(entry: Entry, compiled?: Project) {
  const ticket = ++serial
  try {
    const project = compiled ?? (await compile(entry.source))
    if (ticket !== serial) return
    await onChoose(entry, project)
  } catch (err) {
    toast(String(err))
  }
}
export function updateLibrary(current?: Entry) {
  const id = current?.id ?? switcher.value
  switcher.replaceChildren(...all().map((e) => new Option(e.title, e.id)))
  switcher.value = id
  if (id)
    switcher.style.width =
      Math.min(36, Math.max(14, (switcher.selectedOptions[0]?.text.length || 10) + 2)) + 'em'
  $('count').textContent = String(personal.length)
  $('library').replaceChildren(...[...personal].sort((a, b) => b.updated - a.updated).map(card))
  $('browse').classList.toggle('compact', personal.length > 0)
}
export function options(btn: HTMLElement, e: Entry, inScene = false) {
  if (!menu.hidden && menu.dataset.owner === e.id) {
    menu.hidden = true
    return
  }
  menu.dataset.owner = e.id
  menu.replaceChildren()
  const action = (glyph: string, title: string, cb: () => void) => {
    const button = document.createElement('button')
    button.innerHTML = icon(glyph)
    button.append(title)
    button.onclick = () => {
      menu.hidden = true
      cb()
    }
    menu.append(button)
  }
  action('copy', '复制项目', () => void open(make(e.title + ' · 副本', e.source)))
  action('spark', '复制源码给 AI', () => void copy(e.source))
  action('save', '导出 .ghall', () => download(e))
  if (!e.template) {
    action('edit', '重命名', () => ask(e))
    if (!inScene)
      action('trash', '移除项目', () => {
        const p = document.createElement('p')
        p.textContent = '从此浏览器移除《' + e.title + '》？本地文件会保留。'
        dialog('移除项目', p, '移除', () => {
          personal.splice(personal.indexOf(e), 1)
          persist()
          updateLibrary()
        })
      })
  }
  if (inScene) action('upload', '导入项目', () => file.click())
  menu.hidden = false
  const rect = btn.getBoundingClientRect()
  menu.style.top = Math.max(4, Math.min(rect.bottom + 8, innerHeight - menu.offsetHeight - 8)) + 'px'
  menu.style.left = Math.max(6, rect.right - menu.offsetWidth) + 'px'
}
function card(entry: Entry) {
  const el = document.createElement('article')
  const demo = !!entry.template
  el.className = demo ? 'feature' : 'personal'
  const enter = document.createElement('button')
  enter.className = 'enter'
  const more = document.createElement('button')
  more.className = 'more'
  more.innerHTML = icon('more')
  more.title = '项目操作'
  more.setAttribute('aria-label', entry.title + ' 项目操作')
  more.onclick = () => options(more, entry)
  if (demo) {
    enter.style.backgroundImage = 'url("' + import.meta.env.BASE_URL + 'assets/' + entry.template + '.jpg")'
    enter.innerHTML =
      '<span class="flag">' +
      icon(entry.id === 'recital' ? 'room' : 'wave') +
      '内置示范</span><div class="caption"><strong></strong><small>' +
      icon('note') +
      (entry.id === 'recital' ? '96' : '84') +
      ' BPM <b>·</b> 4 小节 <b>·</b> 双声部</small></div><span class="start">' +
      icon('play') +
      '</span>'
  } else {
    enter.innerHTML =
      '<span class="mini">' + icon('wave') + '</span><div><strong></strong><small></small></div>'
    enter.querySelector('small')!.textContent =
      new Date(entry.updated).toLocaleDateString('zh-CN') + '　.ghall'
  }
  enter.querySelector('strong')!.textContent = entry.title
  enter.onclick = () => void open(entry)
  el.append(enter, more)
  return el
}
async function importFile(f?: File) {
  if (!f) return
  if (!/\.ghall$/i.test(f.name) || f.size > 1048576) {
    toast('请选择不超过 1 MiB 的 .ghall 文件')
    return
  }
  try {
    const source = new TextDecoder('utf-8', { fatal: true }).decode(await f.arrayBuffer())
    const project = await compile(source)
    await open(make(f.name.slice(0, -6) || '导入项目', source), project)
  } catch (e) {
    toast('导入失败 · ' + (e as Error).message)
  }
}
export function initLibrary(choose: typeof onChoose) {
  onChoose = choose
  $('features').append(...demos.map(card))
  updateLibrary()
  switcher.onchange = () => void open(all().find((p) => p.id === switcher.value)!)
  $('new').onclick = () => ask()
  $('cancel').onclick = () => modal.close()
  $('import').onclick = $('browse').onclick = () => file.click()
  file.onchange = () => {
    void importFile(file.files?.[0])
    file.value = ''
  }
  document.addEventListener('pointerdown', (e) => {
    if (!(e.target as HTMLElement).closest('#menu,.more,#more')) menu.hidden = true
  })
  document.addEventListener('keydown', (e) => {
    if (e.key === 'Escape') menu.hidden = true
  })
  document.addEventListener('dragover', (e) => {
    if (!e.dataTransfer?.types.includes('Files')) return
    e.preventDefault()
    $('drag-cover').hidden = false
  })
  document.addEventListener('dragleave', (e) => {
    if (!e.relatedTarget) $('drag-cover').hidden = true
  })
  document.addEventListener('drop', (e) => {
    if (!e.dataTransfer?.types.includes('Files')) return
    e.preventDefault()
    $('drag-cover').hidden = true
    if (!modal.open) void importFile(e.dataTransfer.files[0])
  })
  $('guide').onclick = () => {
    const content = document.createElement('div')
    content.innerHTML =
      '<p>1　复制示范源码和创作提示，粘贴给你常用的 AI。</p><p>2　描述曲风、节奏、声部或收音位置，让它返回完整的 .ghall 文件。</p><p>3　将文件拖到项目大厅，或在演出中打开「AI 源码」粘贴并应用。</p><p>项目在本机编译，页面不会上传你的作品。</p>'
    dialog(
      '用 AI 创作一场演出',
      content,
      '复制示例与提示词',
      () =>
        void copy(
          '请按这份 G-Hall v1 工程改编我的曲目。保持声明语法、visual、每小节 4/4 时值与房间边界。q e h w s 分别是四分、八分、二分、全音符、十六分，R 为休止符。只返回完整可导入的纯文本 .ghall 源码。\n\n' +
            hall,
        ),
    )
  }
}
