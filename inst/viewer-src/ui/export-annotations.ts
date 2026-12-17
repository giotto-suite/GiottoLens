// The annotations' export window (adr/0043): which annotations, the space
// their coordinates are written in (the import's spaces, mapped the other
// way) and the format; Save runs R's save dialog and R writes the file. A file
// there already is replaced only after a tick, unless the dialog asked.
// @ts-ignore: plain JS module
import { askR } from '../core/comms.js';
import { store } from '../core/store.ts';
import { EXPORT_FORMATS, exportNames, saveLabel, savedNote, type ExportChoices } from './export-annotations-model.ts';

const el = <K extends keyof HTMLElementTagNameMap>(tag: K, className = '', text = '') =>
  Object.assign(document.createElement(tag), { className, textContent: text });

let _open: (() => void) | null = null;

// The panel's export button
export function openAnnotationExport(): void {
  if (_open || !store.getState().annotations.length) return;
  openWindow();
}

function openWindow() {
  const overlay = el('div', 'start-overlay');
  const box = el('div', 'start annot-export-dialog');
  const x = el('button', 'start-close', '×');
  x.title = 'close';
  const close = () => { overlay.remove(); window.removeEventListener('keydown', onKey); _open = null; };
  const onKey = (ev: KeyboardEvent) => { if (ev.key === 'Escape') close(); };
  x.addEventListener('click', close);
  overlay.addEventListener('mousedown', ev => { if (ev.target === overlay) close(); });
  window.addEventListener('keydown', onKey);
  _open = close;

  const { annotations, selectedAnnotId } = store.getState();
  const selected = annotations.find(a => a.id === selectedAnnotId);
  const choices: ExportChoices = { which: selected ? 'selected' : 'all', coords: 'data', format: 'geojson' };
  let pending: string | null = null;   // a file R found there already

  const grid = el('div', 'imp-grid');
  const row = (label: string, title: string, ...cell: HTMLElement[]) => {
    const l = el('label', 'imp-label', label);
    l.title = title;
    const c = el('div', 'imp-cell');
    c.append(...cell);
    grid.append(l, c);
  };
  const option = (value: string, text: string, sel: boolean) =>
    Object.assign(el('option', '', text), { value, selected: sel });
  const which = el('select', 'start-select');
  which.append(option('all', `All (${annotations.length})`, choices.which === 'all'),
    ...(selected ? [option('selected', `Selected: ${selected.name}`, choices.which === 'selected')] : []));
  const coords = el('select', 'start-select');
  coords.append(option('data', 'Data coordinates', true));
  const format = el('select', 'start-select');
  format.append(...EXPORT_FORMATS.map(f => option(f.ext, f.label, f.ext === choices.format)));
  row('Annotations', 'all of them, or the one selected in the list', which);
  row('Coordinates', 'the space written: the data\'s, y flipped (10x microns), or an image\'s full-resolution pixels (QuPath)', coords);
  row('Format', 'the file\'s format; its extension is added when the name has none', format);

  const hint = el('div', 'start-hint',
    'Holes and parts are kept, each named in a `name` property. Exported in an image\'s pixels, they import back in the same space.');
  const exists = el('div', 'annot-taken');
  const replace = el('input') as HTMLInputElement; replace.type = 'checkbox';
  const replaceLabel = el('label', 'start-toggle');
  replaceLabel.append(replace, el('span', '', ' Yes, replace it'));
  exists.append(el('div', 'imp-problem'), replaceLabel);
  const status = el('div', 'start-status');
  const save = el('button', 'start-btn primary') as HTMLButtonElement;
  const cancel = el('button', 'start-btn', 'Close');
  const actionsRow = el('div', 'start-actions');
  actionsRow.append(save, cancel);
  cancel.addEventListener('click', close);
  box.append(x, el('div', 'start-title', 'Export annotations'), grid, hint, exists, status, actionsRow);
  overlay.append(box);
  document.body.append(overlay);

  const names = () => exportNames(store.getState().annotations, choices.which, selectedAnnotId);
  function update() {
    save.textContent = saveLabel(names().length, !!pending);
    save.disabled = !!pending && !replace.checked;
    exists.style.display = pending ? '' : 'none';
    (exists.firstChild as HTMLElement).textContent = pending ? `${pending} exists.` : '';
  }
  const changed = () => { pending = null; replace.checked = false; update(); };

  // The spaces, from R (images placed on the data, and the registration's)
  askR('annotation_spaces').then((r: { spaces: { id: string; label: string }[] }) => {
    coords.replaceChildren(...r.spaces.map(s => option(s.id, s.label, s.id === choices.coords)));
  }).catch(() => { /* data coordinates only */ });

  which.addEventListener('change', () => { choices.which = which.value as ExportChoices['which']; changed(); });
  coords.addEventListener('change', () => { choices.coords = coords.value; changed(); });
  format.addEventListener('change', () => { choices.format = format.value; changed(); });
  replace.addEventListener('change', update);
  save.addEventListener('click', async () => {
    const n = names().length;
    save.disabled = true;
    status.textContent = pending ? 'writing…' : 'choosing the file in R…';
    try {
      const r = await askR('annotation_export', { names: names(), coords: choices.coords,
        format: choices.format, ...(pending ? { path: pending, overwrite: true } : {}) });
      pending = null; replace.checked = false;
      if (!r?.path) status.textContent = '';
      else if (r.exists) { pending = r.path; status.textContent = ''; }
      else status.textContent = savedNote(n, r.path);
    } catch (e) { status.textContent = String((e as Error).message); }
    update();
  });

  update();
}
