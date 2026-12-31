// Preferences: lens_preferences() in the viewer, a dialog the tools bar's
// gear opens over the page, as its folder button does the project dialog
// (ui/start.ts). Sections and sub headings expand and collapse; a preference
// that was set is marked and has a reset button, the others show the
// built-in default. Changes go to R, which saves them and sends them back to
// every viewer (core/prefs.ts).
import { loadCatalog } from '../data/catalog.ts';
import { expressionValues } from '../panels/saved-model.ts';
import { sendToR } from '../core/comms.js';
import { prefs, prefDefaults, prefIsSet, onPrefs, type PrefName } from '../core/prefs.ts';
import { SCALE_PRESETS } from '../render/colors.ts';
import { CATEGORY_PALETTES } from '../core/constants.js';
import { THEMES } from './theme.ts';
import { closeRailPopup } from './rail-popup.ts';
import { onEscape } from './escape.ts';
import { buildAssistantOptions } from './assistant-options.ts';

// 'check': an 'on' / 'off' preference as a tick box; 'steps': a number
// preference picked from `options` with a slider, and with `optional` a tick
// box before it: unticked, the preference is 0 (off) and the slider greyed out
type Kind = 'select' | 'palette' | 'catpal' | 'number' | 'range' | 'color' | 'text' | 'values' | 'check' | 'steps';
interface Item { id: PrefName; label: string; kind: Kind; options?: string[]; min?: number; max?: number;
  step?: number; placeholder?: string; title?: string; unit?: string; optional?: boolean }
interface Group { title: string | null; items: Item[] }

const SECTIONS: { title: string; groups: Group[] }[] = [
  { title: 'Colors', groups: [
    { title: 'Page', items: [
      { id: 'theme', label: 'Theme', kind: 'select', options: [...THEMES],
        title: 'The panels and controls, and the canvas behind the cells. The spatial view and scatter plots are dark in every theme.' },
    ] },
    { title: 'Continuous', items: [
      { id: 'seq_palette', label: 'Sequential palette', kind: 'palette',
        options: ['viridis', 'magma', 'inferno', 'plasma', 'cividis', 'turbo', 'gray', 'blue-red'],
        title: 'Colors of sequential (low to high) scales.' },
      { id: 'div_palette', label: 'Divergent palette', kind: 'palette',
        options: ['blue-white-red', 'RdBu', 'PuOr', 'PRGn'],
        title: 'Colors of divergent scales, centered on a midpoint.' },
      { id: 'scale_style', label: 'Continuous scale style', kind: 'select', options: ['divergent', 'sequential'],
        title: 'Style a continuous color scale starts in.' },
      { id: 'gene_style', label: 'Gene color scale style', kind: 'select', options: ['default', 'divergent', 'sequential'],
        title: 'Style of the color scale genes share; default follows the continuous scale style.' },
    ] },
    { title: 'Categories', items: [
      { id: 'cat_palette', label: 'Category palette', kind: 'catpal', options: ['default', 'vivid', 'okabe_ito'],
        title: 'Colors of categories such as clusters; okabe_ito is colorblind-safe.' },
      { id: 'tx_palette', label: 'Transcript palette', kind: 'select', options: ['default', 'vivid'],
        title: 'Colors of transcript points.' },
    ] },
    { title: 'Canvas', items: [
      { id: 'background', label: 'Background color', kind: 'color',
        title: 'Color behind the cells; unset, the theme\'s.' },
      { id: 'overview', label: 'Overview map', kind: 'check',
        title: 'A small map of the whole dataset at the bottom right of the spatial view, with a box for the part in view. Click or drag on it to move there.' },
    ] },
  ] },
  { title: 'Cells', groups: [{ title: null, items: [
    { id: 'outline_color', label: 'Outline color', kind: 'color', title: 'Color of cell outlines.' },
    { id: 'selection_color', label: 'Selection color', kind: 'color', title: 'Color selected cells draw in.' },
    { id: 'outline_width', label: 'Outline width (px)', kind: 'number', min: 0, max: 10, step: 0.01,
      title: 'Width of cell outlines, in screen pixels.' },
    { id: 'outline_opacity', label: 'Outline opacity', kind: 'range', min: 0, max: 1, step: 0.05,
      title: 'Opacity of cell outlines, 0 to 1.' },
    { id: 'fill_opacity', label: 'Fill opacity', kind: 'range', min: 0, max: 1, step: 0.05,
      title: 'Opacity of a colored cell\'s polygon fill, 0 to 1.' },
  ] }] },
  { title: 'Performance', groups: [{ title: null, items: [
    { id: 'draw_polygons', label: 'Draw cell polygons', kind: 'check',
      title: 'Unticked: cells with polygons draw as their mark at every zoom (a viewer\'s own: set_mark(polygons =)).' },
    { id: 'polygons_max_cells', label: 'Max cell polygons', kind: 'number',
      min: 0, max: 1e9, step: 1000,
      title: 'With more cells than this on screen, cells draw as dots and polygons stop loading. A dataset within it shows polygons at every zoom. 0: no limit.' },
    { id: 'polygon_render_distance', label: 'Polygon render distance', kind: 'steps', unit: ' \u00b5m',
      options: ['20', '50', '100', '200', '500', '1000', '2000', '5000'], optional: true,
      title: 'Ticked: in a dataset with more cells than the max, cells draw as dots until the scale bar shows this length or less, then as their polygons. Unticked: polygons draw wherever the cells on screen are within the max.' },
    { id: 'dot_density', label: 'Dot density', kind: 'number', min: 0, max: 100, step: 0.25,
      title: 'Zoomed out, cells drawn as dots are thinned to at most this many per square pixel of the data on screen, an even sample that fills in as you zoom in. 0: every cell.' },
    { id: 'slow_warning', label: 'Slow drawing warning', kind: 'check',
      title: 'A note at the bottom right of the spatial view when panning or zooming drops well under 60 frames a second, pointing here.' },
  ] }] },
  { title: 'Expression', groups: [{ title: null, items: [
    { id: 'expr_values', label: 'Gene picker values', kind: 'values',
      title: 'Expression values the gene picker opens on, when the object has them.' },
    { id: 'de_values', label: 'Comparison values', kind: 'values',
      title: 'Expression values that comparing selections reads, when the object has them.' },
    { id: 'color_by', label: 'Color by at launch', kind: 'text', placeholder: 'e.g. cell_type, leiden_clus',
      title: 'Comma-separated metadata columns; the first one present colors the cells when a viewer starts.' },
  ] }] },
  { title: 'Jobs', groups: [{ title: null, items: [
    { id: 'threads', label: 'Background threads', kind: 'number', min: 1, max: 256, step: 1,
      title: 'Threads imports run with by default.' },
  ] }] },
  { title: 'Projects', groups: [{ title: null, items: [
    { id: 'import_dir', label: 'New projects folder', kind: 'text', placeholder: 'folder of the project open',
      title: 'Folder the new-project dialog starts in; empty, the folder of the project open.' },
  ] }] },
  { title: 'Assistant', groups: [{ title: null, items: [
    // Drawn by ui/assistant-options.ts; listed for the counts and the R code
    { id: 'assistant_provider', label: 'Provider', kind: 'select' },
    { id: 'assistant_model', label: 'Claude model', kind: 'select' },
    { id: 'assistant_model_chatgpt', label: 'ChatGPT model', kind: 'select' },
    { id: 'assistant_model_gemini', label: 'Gemini model', kind: 'select' },
    { id: 'assistant_model_ollama', label: 'Ollama model', kind: 'select' },
  ] }] },
  { title: 'Developer', groups: [{ title: null, items: [
    { id: 'perf_monitor', label: 'Performance monitor', kind: 'select', options: ['off', 'on'],
      title: 'Frame rate, drawing and loading figures over the spatial view, with the benchmark (viewer$perf(), viewer$benchmark()).' },
  ] }] },
];

const ITEMS = SECTIONS.flatMap(s => s.groups.flatMap(g => g.items));
// Where an optional slider was when last on, so a tick puts it back there
const lastOn = new Map<PrefName, number>();
const open = new Set<string>(['Colors', 'Colors/Page', 'Colors/Continuous']);

const el = (tag: string, className = '', text = ''): HTMLElement =>
  Object.assign(document.createElement(tag), { className, textContent: text });
const rgb = (c: number[]) => `rgb(${c[0]},${c[1]},${c[2]})`;
const gradient = (name: string) =>
  `linear-gradient(90deg,${(SCALE_PRESETS[name] ?? []).map(rgb).join(',')})`;

const setPref = (id: PrefName, value: unknown) => sendToR('preferences_set', { set: { [id]: value } });
const resetPref = (ids: PrefName[] | true) => sendToR('preferences_set', { reset: ids });

function control(it: Item): HTMLElement {
  const p = prefs() as unknown as Record<string, unknown>;
  const def = prefDefaults() as unknown as Record<string, unknown>;
  const v = p[it.id];
  const changed = prefIsSet(it.id);
  const row = el('div', 'pref-row' + (changed ? ' pref-set' : ''));
  row.dataset.pref = it.id;
  const lab = el('label', '', it.label);
  lab.title = `${it.label} (${it.id})`;
  const box = el('div', 'pref-ctl');
  if (it.kind === 'select' || it.kind === 'palette' || it.kind === 'catpal') {
    const s = el('select', 'ctl-select') as HTMLSelectElement;
    for (const o of it.options!)
      s.append(new Option(o + (it.unit ?? '') + (o === String(def[it.id]) ? ' (default)' : ''), o));
    s.value = String(v);
    // a number preference picked from a list is sent as a number
    s.addEventListener('change', () => setPref(it.id, typeof def[it.id] === 'number' ? +s.value : s.value));
    box.append(s);
    if (it.kind === 'palette') {
      const bar = el('div', 'pref-bar');
      bar.style.background = gradient(String(v));
      box.append(bar);
    }
    if (it.kind === 'catpal') {
      const sw = el('div', 'pref-swatches');
      for (const c of (CATEGORY_PALETTES as Record<string, number[][]>)[String(v)] ?? []) {
        const e = el('span');
        e.style.background = rgb(c);
        sw.append(e);
      }
      box.append(sw);
    }
  } else if (it.kind === 'number') {
    const i = el('input', 'ctl-input') as HTMLInputElement;
    Object.assign(i, { type: 'number', min: String(it.min), max: String(it.max), step: String(it.step ?? 1) });
    i.value = String(v);
    i.addEventListener('change', () => { if (i.value !== '' && Number.isFinite(+i.value)) setPref(it.id, +i.value); });
    box.append(i);
  } else if (it.kind === 'range') {
    const i = el('input', 'pref-range') as HTMLInputElement;
    Object.assign(i, { type: 'range', min: String(it.min), max: String(it.max), step: String(it.step) });
    i.value = String(v);
    const out = el('span', 'pref-val', String(v));
    i.addEventListener('input', () => { out.textContent = i.value; });
    i.addEventListener('change', () => setPref(it.id, +i.value));
    box.append(i, out);
  } else if (it.kind === 'check') {
    const i = el('input', 'pref-check') as HTMLInputElement;
    i.type = 'checkbox';
    i.checked = v === 'on';
    i.addEventListener('change', () => setPref(it.id, i.checked ? 'on' : 'off'));
    box.append(i);
  } else if (it.kind === 'steps') {
    // One stop per option; a value set from R that is not one shows on the
    // nearest. Off (optional, 0), the slider stays where it was last on.
    const opts = it.options!.map(Number);
    const on = !it.optional || +v! > 0;
    if (on) lastOn.set(it.id, +v!);
    const at = lastOn.get(it.id) ?? opts[Math.floor(opts.length / 2)];
    const near = opts.reduce((b, o, k) => Math.abs(Math.log(o / at)) < Math.abs(Math.log(opts[b] / at)) ? k : b, 0);
    const i = el('input', 'pref-range') as HTMLInputElement;
    Object.assign(i, { type: 'range', min: '0', max: String(opts.length - 1), step: '1' });
    i.value = String(near);
    const out = el('span', 'pref-val wide', on ? `${v}${it.unit ?? ''}` : 'off');
    i.addEventListener('input', () => { out.textContent = `${opts[+i.value]}${it.unit ?? ''}`; });
    i.addEventListener('change', () => setPref(it.id, opts[+i.value]));
    if (it.optional) {
      const c = el('input', 'pref-check') as HTMLInputElement;
      c.type = 'checkbox';
      c.checked = on;
      c.title = 'on or off';
      const slide = (yes: boolean) => {
        box.classList.toggle('pref-off', !yes);
        i.disabled = !yes;
        out.textContent = yes ? `${opts[+i.value]}${it.unit ?? ''}` : 'off';
      };
      slide(on);
      // At once, before R sends the change back
      c.addEventListener('change', () => { slide(c.checked); setPref(it.id, c.checked ? opts[+i.value] : 0); });
      box.classList.add('pref-steps');
      box.append(c);
    }
    box.append(i, out);
  } else if (it.kind === 'color') {
    const i = el('input', 'pref-color') as HTMLInputElement;
    i.type = 'color';
    i.value = String(v);
    i.addEventListener('change', () => setPref(it.id, i.value));
    box.append(i);
  } else if (it.kind === 'text' || it.kind === 'values') {
    const i = el('input', 'ctl-input') as HTMLInputElement;
    i.type = 'text';
    i.value = String(v ?? '');
    i.placeholder = it.placeholder ?? '';
    if (it.kind === 'values') {
      const list = el('datalist') as HTMLDataListElement;
      list.id = `pref-list-${it.id}`;
      // The object's expression values, as the catalog lists them
      void loadCatalog().then(srcs => {
        for (const o of expressionValues(srcs)) list.append(new Option(o, o));
      }).catch(() => {});
      i.setAttribute('list', list.id);
      box.append(list);
    }
    i.addEventListener('change', () => {
      const t = i.value.trim();
      setPref(it.id, t);
    });
    box.append(i);
  }
  const rs = el('button', 'pref-reset', '↺') as HTMLButtonElement;
  rs.title = 'back to the default';
  rs.style.visibility = changed ? 'visible' : 'hidden';
  rs.addEventListener('click', () => resetPref([it.id]));
  row.append(lab, box, rs);
  // What the preference does, under its control
  if (it.title) row.append(el('div', 'pref-hint', it.title));
  return row;
}

function section(key: string, title: string, n: number, fill: (d: HTMLElement) => void, sub = false): HTMLElement {
  const d = el('details', sub ? 'pref-sub' : 'pref-sec') as HTMLDetailsElement;
  d.dataset.section = key;
  d.open = open.has(key);
  d.addEventListener('toggle', () => { if (d.open) open.add(key); else open.delete(key); });
  const s = el('summary');
  s.append(el('span', 'pref-title', title), el('span', 'pref-count', n ? `${n} set` : ''));
  d.append(s);
  fill(d);
  return d;
}

// lens_preferences() call for the preferences that were set
function rCode(): string {
  const p = prefs() as unknown as Record<string, unknown>;
  const set = ITEMS.filter(it => prefIsSet(it.id));
  if (!set.length) return 'lens_preferences()   # every preference at its default';
  const val = (x: unknown): string => typeof x === 'number' ? String(x)
    : typeof x === 'object' && x ? `c(${Object.entries(x).map(([k, c]) => `"${k}" = "${c}"`).join(', ')})`
    : JSON.stringify(x);
  return `lens_preferences(${set.map(it => `\n    ${it.id} = ${val(p[it.id])}`).join(',')})`;
}

// The preferences, in `body`; `stop()` stops them following changes.
// `keepInView`: the section to scroll to as its content arrives
function buildPreferences(body: HTMLElement): { stop(): void; keepInView(section: string): void } {
  // The Assistant section asks R and has steps of its own
  // (ui/assistant-options.ts): it is kept, not drawn again, when a preference
  // changes. The wanted section is followed until the user scrolls
  let inView: string | null = null;
  const follow = () => {
    if (inView) root.querySelector(`details[data-section="${inView}"]`)?.scrollIntoView({ block: 'start' });
  };
  for (const ev of ['wheel', 'pointerdown', 'keydown']) body.addEventListener(ev, () => { inView = null; }, { passive: true });
  const root = el('div', 'ctl-body pref-panel');
  const sections = el('div', 'pref-sections');
  const foot = el('div', 'pref-foot');
  const resetAll = el('button', '', 'reset all') as HTMLButtonElement;
  const showR = el('button', '', 'R code') as HTMLButtonElement;
  const code = el('pre', 'pref-code');
  code.hidden = true;
  resetAll.addEventListener('click', () => resetPref(true));
  showR.addEventListener('click', () => { code.hidden = !code.hidden; });
  const buttons = el('div', 'ctl-actions');
  buttons.append(resetAll, showR);
  foot.append(buttons, el('div', 'pref-note',
    'Only preferences that were set are saved; the others follow GiottoLens defaults.'), code);
  root.append(sections, foot);
  body.append(root);

  const assistantBody = el('div', 'pref-body');
  const assistant = buildAssistantOptions(assistantBody, () => follow());

  const draw = () => {
    sections.replaceChildren(...SECTIONS.map(sec => {
      const n = sec.groups.flatMap(g => g.items).filter(it => prefIsSet(it.id)).length;
      return section(sec.title, sec.title, n, d => {
        if (sec.title === 'Assistant') {
          d.append(assistantBody);
          if ((d as HTMLDetailsElement).open) assistant.load();
          else d.addEventListener('toggle', () => assistant.load(), { once: true });
          return;
        }
        for (const g of sec.groups) {
          if (!g.title) {
            const b = el('div', 'pref-body');
            g.items.forEach(it => b.append(control(it)));
            d.append(b);
            continue;
          }
          const key = `${sec.title}/${g.title}`;
          d.append(section(key, g.title, g.items.filter(it => prefIsSet(it.id)).length, dd => {
            const b = el('div', 'pref-body');
            g.items.forEach(it => b.append(control(it)));
            dd.append(b);
          }, true));
        }
      });
    }));
    code.textContent = rCode();
  };
  draw();
  const off = onPrefs(() => draw());
  return {
    stop() { off(); assistant.destroy(); },
    keepInView(section) { inView = section; follow(); },
  };
}

// Opens the preferences at one section, expanded (the slow-drawing note,
// ui/slow-notice.ts); set by initPreferencesButton()
let _openAt: ((section: string) => void) | null = null;
export function openPreferences(section: string): void { _openAt?.(section); }

// The tools bar's gear: the preferences in a dialog over the page, closed by
// its ×, a click outside it or Escape
export function initPreferencesButton(btn: HTMLElement, signal?: AbortSignal) {
  let overlay: HTMLElement | null = null;
  let built: ReturnType<typeof buildPreferences> | null = null;
  let offEsc = () => {};
  let before: string[] | null = null;
  const close = () => {
    if (before) {
      open.clear();
      before.forEach(s => open.add(s));
      before = null;
    }
    built?.stop();
    built = null;
    offEsc();
    overlay?.remove();
    overlay = null;
    btn.classList.remove('active');
  };
  btn.addEventListener('click', () => {
    if (overlay) { close(); return; }
    closeRailPopup();
    overlay = el('div', 'start-overlay');
    overlay.addEventListener('mousedown', ev => { if (ev.target === overlay) close(); });
    const box = el('div', 'start pref-dialog');
    const x = el('button', 'start-close', '\u00d7') as HTMLButtonElement;
    x.title = 'close';
    x.addEventListener('click', close);
    const body = el('div', 'pref-dialog-body');
    box.append(x, el('div', 'start-title', 'Preferences'), body);
    overlay.append(box);
    document.body.append(overlay);
    built = buildPreferences(body);
    offEsc = onEscape(close, overlay);
    btn.classList.add('active');
  });
  _openAt = section => {
    // That section alone is expanded; the others as they were, once closed
    if (!overlay) {
      before = [...open];
      open.clear();
    }
    open.add(section);
    if (!overlay) btn.click();
    const d = overlay?.querySelector<HTMLDetailsElement>(`details[data-section="${section}"]`);
    if (d) { d.open = true; built?.keepInView(section); }
  };
  signal?.addEventListener('abort', () => { close(); _openAt = null; });
}

// For tests
export const preferenceIds = (): PrefName[] => ITEMS.map(it => it.id);
