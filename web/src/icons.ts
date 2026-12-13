const paths: Record<string, string> = {
  plus: 'M12 4v16M4 12h16',
  copy: 'M8 8h12v13H8zM16 8V3H3v14h5',
  upload: 'M12 17V3M6 9l6-6 6 6M3 15v5h18v-5',
  file: 'M5 2h9l5 5v15H5zM14 2v6h5M8 14h8m-4-4v8',
  library: 'M3 5h5l2 2h11v13H3zM3 10h18',
  spark:
    'M10 4Q9 13 2 13Q9 14 10 22Q11 14 18 13Q11 12 10 4ZM18 2Q17.5 6 14 6Q17.5 6.4 18 10Q18.4 6.5 22 6Q18.5 5.5 18 2Z',
  camera: 'M2 7h5l2-3h6l2 3h5v13H2zM16 13a4 4 0 1 1-8 0 4 4 0 1 1 8 0',
  film: 'M3 6h12v12H3zM15 10l6-4v12l-6-4z',
  arr: 'M4 12h16M11 5l-7 7 7 7',
  down: 'M6 9l6 6 6-6',
  right: 'M4 12h16m-7-7 7 7-7 7',
  trash: 'M4 7h16M9 7V4h6v3M6 7l1 14h10l1-14M10 11v6m4-6v6',
  more: 'M5 12h.1M12 12h.1M19 12h.1',
  edit: 'M4 16L17 3l4 4L8 20l-5 1 1-5ZM14 6l4 4',
  room: 'M3 21h18M5 18V9m5 9V9m4 9V9m5 9V9M2 7l10-5 10 5z',
  mic: 'M9 5a3 3 0 016 0v6a3 3 0 01-6 0z M5 10v1a7 7 0 0014 0v-1 M12 18v4m-4 0h8',
  harp: 'M4 4C10 2 10 11 19 6L9 20H4z M8 6v11m4-9v6m4-6v2M3 22h8',
  layers: 'M2 7l10-5 10 5-10 5z M2 12l10 5 10-5M2 17l10 5 10-5',
  save: 'M12 3v12m-5-5 5 5 5-5M4 15v5h16v-5',
  store: 'M4 3h12l5 5v13H3V3z M8 3v6h8V3M7 21v-8h10v8',
  reset: 'M3 4v6h6M3.6 10A8.5 8.5 0 1112 20.5a8.6 8.6 0 01-7.2-4',
  tune: 'M3 6h4m4 0h10M3 12h11m4 0h3M3 18h6m4 0h8M7 4v4h4V4zM14 10v4h4v-4zM9 16v4h4v-4z',
  note: 'M9 17V5l11-2v12M9 17a3.5 2.8 0 11-7 0 3.5 2.8 0 017 0M20 15a3.5 2.8 0 11-7 0 3.5 2.8 0 017 0',
  wave: 'M2 12h2m3-5v10m5-14v18m5-15v12m4-8v4',
  ear: 'M3 15v-4a9 9 0 0118 0v4M3 13h4v7H5a2 2 0 01-2-2zM21 13h-4v7h2a2 2 0 002-2z',
  ray: 'M3 17L9 5l5 14 7-13M2 5h14M9 19h13',
  grid: 'M3 3h18v18H3z M9 3v18M15 3v18M3 9h18M3 15h18',
  cube: 'M12 2l9 5v10l-9 5-9-5V7zM3 7l9 5 9-5M12 12v10',
  focus: 'M3 9V4h5m8 0h5v5M3 15v5h5m8 0h5v-5M16 12a4 4 0 11-8 0 4 4 0 018 0',
  mouse: 'M5 9a7 7 0 0114 0v6a7 7 0 01-14 0zM12 6v4',
  code: 'M7 6l-6 6 6 6M17 6l6 6-6 6M14 3l-4 18',
  chevron: 'M9 6l6 6-6 6',
  close: 'M5 5l14 14M19 5L5 19',
  check: 'M4 12l5 5L20 6',
  back: 'M5 5v14M19 5L8 12l11 7z',
  play: 'M7 4l13 8-13 8z',
  pause: 'M6 4h4v16H6zM14 4h4v16h-4z',
  loop: 'M17 2l4 4-4 4M3 11v-1a4 4 0 014-4h14M7 22l-4-4 4-4M21 13v1a4 4 0 01-4 4H3',
}
export function icon(name: string) {
  const fill = ['play', 'pause', 'back'].includes(name) ? 'currentColor' : 'none'
  return (
    '<svg viewBox="0 0 24 24" aria-hidden="true" fill="' +
    fill +
    '" stroke="currentColor" stroke-width="1.7" stroke-linejoin="round" stroke-linecap="round"><path d="' +
    paths[name] +
    '"/></svg>'
  )
}
export function icons() {
  document.querySelectorAll<HTMLElement>('[data-i]').forEach((el) => (el.outerHTML = icon(el.dataset.i!)))
}
