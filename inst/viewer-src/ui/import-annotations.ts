// The annotations' import window (adr/0043): it opens empty; a file of shapes
// (GeoJSON, GeoPackage, Shapefile, KML, GML, WKT) is chosen in R's dialog from
// it, then shown over a sample of the cells, with the choices R's
// import_annotations() takes. R reads and maps the file (askR); the page only
// draws what R sent and adds what R prepared (ui/annotations.js addImported()).
// @ts-ignore: plain JS module
import { askR } from '../core/comms.js';
import { store } from '../core/store.ts';
// @ts-ignore: plain JS module
import { state } from '../core/state.js';
// @ts-ignore: plain JS module
import { addImported } from './annotations.js';
import {
  kept, takenNames, importButton, takenNote, spaceLabel, propLabel, previewBox, toCanvas,
  FORMATS, type Inspect, type Choices,
} from './import-annotations-model.ts';

const el = <K extends keyof HTMLElementTagNameMap>(tag: K, className = '', text = '') =>
  Object.assign(document.createElement(tag), { className, textContent: text });

const PREVIEW_W = 640, PREVIEW_H = 300;
const MAX_DOTS = 40000;

let _open: (() => void) | null = null;

// The panel's button: the window, with no file yet
export function openAnnotationImport(): void {
  if (_open) return;
  openWindow();
}

function shell(title: string) {
  const overlay = el('div', 'start-overlay');
  const box = el('div', 'start annot-import-dialog');
  const x = el('button', 'start-close', '×');
  x.title = 'close';
  const close = () => { overlay.remove(); window.removeEventListener('keydown', onKey); _open = null; };
  const onKey = (ev: KeyboardEvent) => { if (ev.key === 'Escape') close(); };
  x.addEventListener('click', close);
  overlay.addEventListener('mousedown', ev => { if (ev.target === overlay) close(); });
  window.addEventListener('keydown', onKey);
  box.append(x, el('div', 'start-title', title));
  overlay.append(box);
  _open = close;
  return { overlay, box, close };
}

function openWindow() {
  let info: Inspect | null = null;
  const choices: Choices = { removeBackground: false, overwrite: false };
  const { overlay, box, close } = shell('Import annotations');

  // The file: R's dialog, from this button; another file starts over
  const fileRow = el('div', 'annot-file');
  const file = el('div', 'imp-dir', 'No file chosen');
  const choose = el('button', 'start-btn', 'Choose file…');
  choose.title = 'pick the file in R\'s file dialog';
  fileRow.append(file, choose);
  const formats = el('div', 'start-hint', FORMATS);
  const details = el('div', 'annot-import-details');
  const counts = el('div', 'imp-info');
  const problem = el('div', 'imp-problem');
  const offData = el('div', 'imp-warn');   // the shapes miss the data
  const canvas = el('canvas', 'annot-preview') as HTMLCanvasElement;
  canvas.width = PREVIEW_W * devicePixelRatio; canvas.height = PREVIEW_H * devicePixelRatio;
  canvas.style.width = `${PREVIEW_W}px`; canvas.style.height = `${PREVIEW_H}px`;
  const legend = el('div', 'start-hint',
    'Grey: the cells. Outlines: the polygons as they will land; red: the one background removal drops.');

  const grid = el('div', 'imp-grid');
  const row = (label: string, title: string, ...cell: HTMLElement[]) => {
    const l = el('label', 'imp-label', label);
    l.title = title;
    const c = el('div', 'imp-cell');
    c.append(...cell);
    grid.append(l, c);
  };
  const coords = el('select', 'start-select');
  const nameCol = el('select', 'start-select');
  const bg = el('input') as HTMLInputElement; bg.type = 'checkbox';
  const bgNote = el('span', 'start-hint');
  row('Coordinates', 'The space the file\'s x, y are in: the data\'s, or an image\'s full-resolution pixels (QuPath)', coords);
  row('Names from', 'The property each annotation is named by; blank ones get annotation_<n>, repeated ones _2, _3, …', nameCol);
  row('Remove background', 'Leave out a polygon spanning more than 90% of the file, as Giotto does for segmentation masks. Off: in an annotation file that is the largest region.', bg, bgNote);

  const taken = el('div', 'annot-taken');
  const overwrite = el('input') as HTMLInputElement; overwrite.type = 'checkbox';
  const overwriteLabel = el('label', 'start-toggle');
  const overwriteText = el('span');
  overwriteLabel.append(overwrite, overwriteText);
  taken.append(el('div', 'imp-problem'), overwriteLabel);

  const status = el('div', 'start-status');
  const go = el('button', 'start-btn primary', 'Import');
  const cancel = el('button', 'start-btn', 'Cancel');
  const actionsRow = el('div', 'start-actions');
  actionsRow.append(go, cancel);
  cancel.addEventListener('click', close);

  details.append(counts, problem, canvas, offData, legend, grid, taken);
  box.append(fileRow, formats, details, status, actionsRow);
  document.body.append(overlay);

  const inUse = () => store.getState().annotations.map(a => a.name);

  function fillSelects() {
    const i = info;
    if (!i) return;
    coords.replaceChildren(...(i.spaces ?? []).map(s => Object.assign(el('option', '', spaceLabel(s)),
      { value: s.id, selected: s.id === i.coords })));
    const none = Object.assign(el('option', '', '(none: annotation_<n>)'), { value: '', selected: !i.name_col });
    nameCol.replaceChildren(none, ...(i.properties ?? []).filter(p => p.filled > 0).map(p =>
      Object.assign(el('option', '', propLabel(p)), { value: p.name, selected: p.name === i.name_col })));
  }

  function draw() {
    if (!info) return;
    const ctx = canvas.getContext('2d')!;
    ctx.setTransform(devicePixelRatio, 0, 0, devicePixelRatio, 0, 0);
    ctx.clearRect(0, 0, PREVIEW_W, PREVIEW_H);
    const feats = info.features ?? [];
    const ext = (info as Inspect & { extent?: { xmin: number; xmax: number; ymin: number; ymax: number } }).extent;
    const box = previewBox(feats, ext);
    if (!box) return;
    const at = toCanvas(box, PREVIEW_W, PREVIEW_H);
    const css = getComputedStyle(document.body);
    // A sample of the cells, so the polygons are seen on the tissue
    const cells = state.cells;
    if (cells?.n) {
      ctx.fillStyle = css.getPropertyValue('--fg-4') || '#777';
      const step = Math.max(1, Math.floor(cells.n / MAX_DOTS));
      for (let i = 0; i < cells.n; i += step) {
        const [px, py] = at([cells.x[i], cells.y[i]]);
        ctx.fillRect(px, py, 1, 1);
      }
    }
    for (const f of feats) {
      const dropped = choices.removeBackground && f.background;
      ctx.strokeStyle = f.background && choices.removeBackground ? '#e5484d'
        : (css.getPropertyValue('--accent-fg') || '#4aa3ff');
      ctx.setLineDash(dropped ? [4, 3] : []);
      ctx.lineWidth = 1.5;
      ctx.beginPath();
      for (const part of f.polys) for (const ring of part) {
        ring.forEach((p, i) => { const [x, y] = at(p); if (i) ctx.lineTo(x, y); else ctx.moveTo(x, y); });
        ctx.closePath();
      }
      ctx.stroke();
    }
    ctx.setLineDash([]);
  }

  function update() {
    const b = importButton(info, choices, inUse());
    go.textContent = b.label;
    (go as HTMLButtonElement).disabled = b.disabled;
    go.title = b.why ?? '';
    details.style.display = info ? '' : 'none';
    file.textContent = info?.path ?? 'No file chosen';
    choose.textContent = info ? 'Choose another…' : 'Choose file…';
    if (!info) return;
    problem.textContent = info.problem ?? '';
    offData.textContent = info.warning ?? '';
    offData.style.display = info.warning ? '' : 'none';
    const n = kept(info, choices).length;
    counts.replaceChildren(
      el('span', 'imp-chip', `${info.n} polygon${info.n === 1 ? '' : 's'}`),
      ...(info.dropped ? [el('span', 'imp-chip', `${info.dropped} other feature${info.dropped === 1 ? '' : 's'} left out`)] : []),
      ...(choices.removeBackground && n < (info.features?.length ?? 0) ? [el('span', 'imp-chip', `${(info.features?.length ?? 0) - n} background left out`)] : []));
    const bgCount = (info.features ?? []).filter(f => f.background).length;
    bgNote.textContent = bgCount ? `would drop ${bgCount}` : 'none to drop';
    const names = takenNames(info, choices, inUse());
    (taken.firstChild as HTMLElement).textContent = takenNote(names);
    overwriteText.textContent = ` Yes, replace ${names.length === 1 ? 'it' : 'them'}`;
    taken.style.display = names.length ? '' : 'none';
    if (!names.length) { choices.overwrite = false; overwrite.checked = false; }
    for (const c of [coords, nameCol, bg]) (c as HTMLInputElement).disabled = !!info.problem;
    draw();
  }

  // R's dialog; a cancelled one leaves the window as it was
  async function chooseFile() {
    status.textContent = 'choosing a file in R…';
    (choose as HTMLButtonElement).disabled = true;
    try {
      const got = await askR('annotation_file');
      status.textContent = '';
      if (got?.path) {
        info = got as Inspect;
        choices.removeBackground = false; bg.checked = false;
        choices.overwrite = false; overwrite.checked = false;
      }
    } catch (e) { status.textContent = String((e as Error).message); }
    (choose as HTMLButtonElement).disabled = false;
    fillSelects();
    update();
  }

  async function reinspect() {
    if (!info) return;
    status.textContent = 'reading…';
    try {
      // name_col "": none (R guesses only on the first read)
      info = await askR('annotation_inspect', { path: info.path, coords: coords.value || null,
        name_col: nameCol.value });
      status.textContent = '';
    } catch (e) { status.textContent = String((e as Error).message); }
    fillSelects();
    update();
  }

  choose.addEventListener('click', chooseFile);
  coords.addEventListener('change', reinspect);
  nameCol.addEventListener('change', reinspect);
  bg.addEventListener('change', () => { choices.removeBackground = bg.checked; update(); });
  overwrite.addEventListener('change', () => { choices.overwrite = overwrite.checked; update(); });
  go.addEventListener('click', async () => {
    if (!info) return;
    (go as HTMLButtonElement).disabled = true;
    status.textContent = 'importing…';
    try {
      const r = await askR('annotation_import', { path: info.path, coords: info.coords,
        name_col: info.name_col ?? '', remove_background: choices.removeBackground,
        overwrite: choices.overwrite });
      addImported(r);
      close();
    } catch (e) {
      status.textContent = String((e as Error).message);
      update();
    }
  });

  fillSelects();
  update();
}
