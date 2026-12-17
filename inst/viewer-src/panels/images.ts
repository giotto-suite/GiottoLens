// The images panel: per image, visibility, and for single-channel images
// colour and contrast (the pixel values drawn as black and as full colour, on
// one track with two thumbs, labelled min and max, over a histogram of the
// image's pixels). RGB images draw as they are. "add image" opens a
// choice of image type, then asks R to open a file dialog and add the chosen
// file as that type (LensViewer$add_image()).
import { state } from '../core/state.js';
import { store, actions, type ImageVis } from '../core/store.ts';
import { sendToR, onMessage, isConnected } from '../core/comms.js';
import type { PanelHandle } from './dock.ts';

type RGB = [number, number, number];
const hex = ([r, g, b]: number[]) => '#' + [r, g, b].map(v => v.toString(16).padStart(2, '0')).join('');
const rgb = (h: string) => [1, 3, 5].map(i => parseInt(h.slice(i, i + 2), 16)) as RGB;
const THUMB = 16;   // px, as in index.html

// A contrast value as shown: whole numbers on an integer track, else 3 digits
const fmt = (v: number, step: number) => step >= 1 ? String(Math.round(v)) : String(Number(v.toPrecision(3)));

// One track, two thumbs that cannot pass each other: two range inputs
// stacked (keyboard and touch work as on any slider). `onChange([lo, hi])`.
// Under the track, the two values labelled min and max; each thumb's tooltip
// says what it does and the R call for the current values (set_image()).
function dualRange(name: string, [min, max]: [number, number], step: number, onChange: (v: [number, number]) => void,
                   hist?: number[]) {
  const el = Object.assign(document.createElement('div'), { className: 'img-range' });
  // Above the track, the pixels' histogram (log counts), spanning the thumbs'
  // travel so a value on it sits over the thumb that would set it
  let histPath: SVGPathElement | null = null;
  let curve: SVGPolylineElement | null = null;
  if (hist?.length) {
    const NS = 'http://www.w3.org/2000/svg';
    const svg = document.createElementNS(NS, 'svg');
    svg.setAttribute('class', 'range2-hist');
    svg.setAttribute('viewBox', `0 0 ${hist.length} 1`);
    svg.setAttribute('preserveAspectRatio', 'none');
    svg.setAttribute('aria-hidden', 'true');
    histPath = document.createElementNS(NS, 'path');
    histPath.setAttribute('d', histogramPath(hist));
    // The transfer line, as in ImageJ's Brightness/Contrast: black up to min,
    // a straight ramp to full colour at max, full colour above
    curve = document.createElementNS(NS, 'polyline');
    curve.setAttribute('class', 'range2-curve');
    curve.setAttribute('vector-effect', 'non-scaling-stroke');
    svg.append(histPath, curve);
    const t = document.createElementNS(NS, 'title');
    t.textContent = 'pixels at each value (log scale), from a sample of the image; ' +
      'the line is how bright each value is drawn: black up to min, full colour from max';
    svg.append(t);
    el.append(svg);
  }
  const range = Object.assign(document.createElement('div'), { className: 'range2' });
  const track = Object.assign(document.createElement('div'), { className: 'range2-track' });
  const fill = Object.assign(document.createElement('div'), { className: 'range2-fill' });
  const input = (label: string) => {
    const i = Object.assign(document.createElement('input'),
      { type: 'range', min: String(min), max: String(max), step: String(step) });
    i.setAttribute('aria-label', label);
    return i;
  };
  const lo = input('contrast min: black at'), hi = input('contrast max: full colour at');
  range.append(track, fill, lo, hi);
  const loLabel = Object.assign(document.createElement('span'), { className: 'range2-lo' });
  const hiLabel = Object.assign(document.createElement('span'), { className: 'range2-hi' });
  const labels = Object.assign(document.createElement('div'), { className: 'range2-labels' });
  labels.append(loLabel, hiLabel);
  el.append(range, labels);

  const frac = (v: number) => (v - min) / (max - min || 1);
  // The labels show the values set, which from R may lie outside the track
  const paint = (a = Number(lo.value), b = Number(hi.value)) => {
    const fa = frac(Number(lo.value)), fb = frac(Number(hi.value));
    // A thumb's centre runs from THUMB/2 to width - THUMB/2
    fill.style.left  = `calc(${THUMB / 2}px + (100% - ${THUMB}px) * ${fa})`;
    fill.style.width = `calc((100% - ${THUMB}px) * ${fb - fa})`;
    // Where the thumbs meet, the one that can still move away stays on top
    lo.style.zIndex = fa > 0.5 ? '2' : '';
    if (curve) curve.setAttribute('points', transferPoints(a, b, min, max, hist!.length));
    const va = fmt(a, step), vb = fmt(b, step);
    loLabel.textContent = `min ${va}`;
    hiLabel.textContent = `max ${vb}`;
    const r = `\nR: viewer$set_image("${name}", contrast = c(${va}, ${vb}))`;
    lo.title = `min ${va}: pixel values at or below it are drawn black${r}`;
    hi.title = `max ${vb}: pixel values at or above it are drawn in full colour${r}`;
  };
  lo.addEventListener('input', () => {
    if (Number(lo.value) > Number(hi.value) - step) lo.value = String(Number(hi.value) - step);
    paint(); onChange([Number(lo.value), Number(hi.value)]);
  });
  hi.addEventListener('input', () => {
    if (Number(hi.value) < Number(lo.value) + step) hi.value = String(Number(lo.value) + step);
    paint(); onChange([Number(lo.value), Number(hi.value)]);
  });
  return {
    el,
    set([a, b]: number[], color: string) {
      // Values from R may lie outside the track; the thumbs stop at its ends
      lo.value = String(a); hi.value = String(b);
      fill.style.background = color;
      if (histPath) histPath.style.fill = color;
      paint(a, b);
    },
  };
}

// An area under the bins' heights (0..1), x in bins and y down from 1
export function histogramPath(h: number[]): string {
  let d = 'M0 1';
  h.forEach((v, i) => { const y = 1 - Math.max(0, Math.min(1, v)); d += ` L${i} ${y} L${i + 1} ${y}`; });
  return d + ` L${h.length} 1 Z`;
}

// The transfer line's points in the histogram's coordinates (x: 0..bins over
// [min, max], y: 1 at the bottom): black up to `lo`, full colour from `hi`.
// Limits set from R may lie past the track; the line is then cut at its ends
export function transferPoints(lo: number, hi: number, min: number, max: number, bins: number): string {
  const x = (v: number) => (v - min) / (max - min || 1) * bins;
  const y = (v: number) => 1 - Math.max(0, Math.min(1, (v - lo) / (hi - lo || 1)));
  const xs = [0, x(lo), x(hi), bins].map(v => Math.max(0, Math.min(bins, v)));
  return [...new Set(xs)].sort((p, q) => p - q)
    .map(px => `${px},${y(min + px / bins * (max - min))}`).join(' ');
}

type ImageType = 'xenium' | 'if' | 'he';
const IMAGE_TYPES: { type: ImageType; title: string; text: string }[] = [
  { type: 'xenium', title: '10x Xenium image', text: "A morphology image from a Xenium output folder, read with Giotto's Xenium reader and placed in microns" },
  { type: 'if', title: 'IF', text: 'An immunofluorescence image, placed inside the data, to register by landmarks' },
  { type: 'he', title: 'H&E', text: 'An H&E image, placed inside the data, to register by landmarks' },
];

// The image type picker: one tile per type over the page. `onPick(type)`;
// Escape, a click outside or "cancel" closes it without a choice.
function pickImageType(onPick: (type: ImageType) => void): void {
  const overlay = Object.assign(document.createElement('div'), { className: 'lens-modal' });
  const box = Object.assign(document.createElement('div'), { className: 'lens-modal-box' });
  const head = Object.assign(document.createElement('div'), { className: 'lens-modal-title', textContent: 'add image' });
  const tiles = Object.assign(document.createElement('div'), { className: 'img-type-tiles' });
  const cancel = Object.assign(document.createElement('button'), { className: 'lens-modal-cancel', textContent: 'cancel' });
  const close = () => { overlay.remove(); document.removeEventListener('keydown', onKey); };
  const onKey = (e: KeyboardEvent) => { if (e.key === 'Escape') close(); };
  for (const t of IMAGE_TYPES) {
    const tile = Object.assign(document.createElement('button'), { className: 'img-type-tile' });
    tile.dataset.type = t.type;
    tile.append(Object.assign(document.createElement('span'), { className: 'img-type-title', textContent: t.title }),
      Object.assign(document.createElement('span'), { className: 'img-type-text', textContent: t.text }));
    tile.addEventListener('click', () => { close(); onPick(t.type); });
    tiles.append(tile);
  }
  cancel.addEventListener('click', close);
  overlay.addEventListener('click', e => { if (e.target === overlay) close(); });
  document.addEventListener('keydown', onKey);
  box.append(head, tiles, cancel);
  overlay.append(box);
  document.body.append(overlay);
}

interface Row {
  item: HTMLElement; check: HTMLInputElement;
  color?: HTMLInputElement; range?: ReturnType<typeof dualRange>;
}

export function createImagesPanel(body: HTMLElement): PanelHandle {
  const list = Object.assign(document.createElement('div'), { className: 'ctl-body img-list' });
  body.append(list);
  const rows = new Map<string, Row>();

  const actionsRow = Object.assign(document.createElement('div'), { className: 'ctl-actions img-actions' });
  const add = Object.assign(document.createElement('button'), { className: 'img-add', textContent: 'add image',
    title: 'choose an image file (TIFF) in a dialog R opens; it can then be registered in the register panel' });
  const note = Object.assign(document.createElement('div'), { className: 'img-add-status' });
  actionsRow.append(add);
  list.append(actionsRow, note);
  if (!state.images?.size) note.textContent = 'no images';
  add.addEventListener('click', () => {
    if (!isConnected()) { note.textContent = 'R is not connected'; return; }
    pickImageType(type => {
      add.disabled = true;
      note.classList.remove('img-add-error');
      note.textContent = 'choose a file in the dialog R opened';
      sendToR('choose_image', { type });
    });
  });
  const offResult = onMessage('add_image_result', (r: { cancelled?: boolean; added?: string; error?: string }) => {
    add.disabled = false;
    note.textContent = r?.error ? r.error : r?.added ? `added ${r.added}` : state.images?.size ? '' : 'no images';
    note.classList.toggle('img-add-error', !!r?.error);
  });

  for (const [name, img] of state.images ?? []) {
    const item = Object.assign(document.createElement('div'), { className: 'img-item' });
    const head = Object.assign(document.createElement('div'), { className: 'alpha-row' });
    const check = Object.assign(document.createElement('input'), { type: 'checkbox' });
    const label = Object.assign(document.createElement('span'), { className: 'img-name', textContent: name, title: name });
    check.addEventListener('change', () => actions.setImage(name, { show: check.checked }));
    item.append(head);
    list.appendChild(item);

    if (img.rgb) {
      head.append(check, label, Object.assign(document.createElement('span'), { className: 'img-tag', textContent: 'RGB' }));
      rows.set(name, { item, check });
      continue;
    }

    const color = Object.assign(document.createElement('input'), { type: 'color', className: 'img-color', title: 'colour' });
    color.addEventListener('input', () => actions.setImage(name, { color: rgb(color.value) }));
    head.append(check, color, label);

    const [d0, d1] = img.domain;
    const step = Number.isInteger(d0) && Number.isInteger(d1) && d1 - d0 > 100 ? 1 : (d1 - d0) / 1000;
    const range = dualRange(name, img.domain, step, contrast => actions.setImage(name, { contrast }), img.hist);
    const contrast = Object.assign(document.createElement('div'), { className: 'img-contrast' });
    contrast.append(range.el);
    item.append(contrast);
    rows.set(name, { item, check, color, range });
  }

  const sync = (images: Record<string, ImageVis>) => {
    for (const [name, r] of rows) {
      const v = images[name];
      if (!v) continue;
      r.check.checked = v.show;
      r.item.classList.toggle('item-off', !v.show);
      if (!r.range || !v.color || !v.contrast) continue;
      r.color!.value = hex(v.color);
      r.range.set(v.contrast, hex(v.color));
    }
  };
  sync(store.getState().images);
  const offSync = store.subscribe(s => s.images, sync);
  return { destroy: () => { offSync(); offResult(); } };
}
