// The start page's new project form (adr/0036): a technology, the dataset
// folder, the project's name, description and folder, then the import form
// R detects (ui/import.ts). R reads the sample's name and the default folder
// (`import_name`) and the form (`import_detect`); Create project imports
// into a new folder named for the project in the folder shown (`import_run`
// with `new_project`). The name and description follow the dataset until
// edited; the run's details R read show under the name. Only the
// technology row shows until one is picked.
// @ts-ignore: plain JS module
import { askR } from '../core/comms.js';
import { drawImportForm, statusOf } from './import.ts';
import type { ImportForm } from './import-model.ts';
import { PLATFORMS } from './platforms.ts';
import { auto, blocked, cleanName, detailRows, edit, fill, joinPath, validName } from './create-model.ts';

function el<K extends keyof HTMLElementTagNameMap>(tag: K, cls?: string, text?: string): HTMLElementTagNameMap[K] {
  const e = document.createElement(tag);
  if (cls) e.className = cls;
  if (text != null) e.textContent = text;
  return e;
}

function button(text: string, onClick: () => void, cls = 'start-btn'): HTMLButtonElement {
  const b = el('button', cls, text);
  b.type = 'button';
  b.addEventListener('click', onClick);
  return b;
}

// Draws the form in `host`. `cancel` closes it; `openSnapshot` opens what
// was imported.
export function showCreate(root: HTMLElement, host: HTMLElement, cancel: () => void,
  openSnapshot: (path: string, name: string, anchor: HTMLElement) => void) {
  const say = statusOf(root);
  say('');
  let platform = '';
  let dir = '';
  let parent = '';
  let parentPicked = false;
  let name = auto();
  let desc = auto();
  let refresh = () => {};
  // The detection asked last: answers to earlier ones are dropped
  let seq = 0;

  const state = () => ({ platform, dir, name: name.value, parent });

  // Technology
  const tech = el('div', 'create-tech');
  tech.setAttribute('role', 'radiogroup');
  tech.setAttribute('aria-label', 'technology');
  for (const p of PLATFORMS) {
    const b = el('button', 'create-tech-btn');
    b.type = 'button';
    b.dataset.platform = p.id;
    b.innerHTML = p.icon;
    b.append(el('span', 'create-tech-label', p.label));
    b.disabled = !p.importable;
    b.title = p.importable ? p.label : `${p.label}: import is not available yet`;
    b.setAttribute('role', 'radio');
    b.setAttribute('aria-checked', 'false');
    b.addEventListener('click', () => {
      platform = p.id;
      rest.hidden = false;
      for (const x of tech.querySelectorAll<HTMLElement>('.create-tech-btn')) {
        const on = x.dataset.platform === p.id;
        x.classList.toggle('active', on);
        x.setAttribute('aria-checked', String(on));
      }
      detect();
    });
    tech.append(b);
  }

  // Dataset
  const dirShown = el('span', 'imp-path empty', 'no dataset folder');
  const dirRow = el('div', 'start-open create-dir');
  dirRow.append(dirShown, button('Folder\u2026', async () => {
    try {
      const r = await askR('browse', { purpose: 'dataset' });
      if (!r.path) return;
      dir = r.path;
      dirShown.textContent = r.path;
      dirShown.title = r.path;
      dirShown.classList.remove('empty');
      detect();
    } catch (e: any) { say(e.message, true); }
  }, 'start-btn imp-choose'));

  // Project
  const grid = el('div', 'imp-grid imp-project');
  const nameIn = el('input', 'start-input create-name');
  nameIn.spellcheck = false;
  nameIn.autocomplete = 'off';
  nameIn.placeholder = 'read from the dataset';
  const nameHint = el('div', 'start-sub create-hint');
  const details = el('div', 'imp-info create-details');
  const nameCell = el('div', 'create-field');
  nameCell.append(nameIn, nameHint, details);
  nameIn.addEventListener('input', () => {
    name = edit(nameIn.value.trim());
    drawName();
    drawFolder();
    refresh();
  });
  // Typed characters R does not take become '_' when the field is left
  nameIn.addEventListener('change', () => {
    const c = cleanName(nameIn.value);
    if (c !== nameIn.value) {
      nameIn.value = c;
      name = edit(c);
      drawName();
      drawFolder();
      refresh();
    }
  });
  const descIn = el('textarea', 'start-input create-desc');
  descIn.rows = 2;
  descIn.placeholder = 'optional';
  descIn.addEventListener('input', () => { desc = edit(descIn.value); });
  const folderShown = el('span', 'imp-path create-folder');
  const folderCell = el('div', 'imp-cell');
  folderCell.append(folderShown, button('Folder\u2026', async () => {
    try {
      const r = await askR('browse', { purpose: 'parent', from: parent });
      if (!r.path) return;
      parent = r.path;
      parentPicked = true;
      drawFolder();
      refresh();
    } catch (e: any) { say(e.message, true); }
  }, 'start-btn imp-choose'));
  grid.append(el('label', 'imp-label', 'Name'), nameCell,
    el('label', 'imp-label', 'Description'), descIn,
    el('label', 'imp-label', 'Project folder'), folderCell);

  let source = '';
  function drawName() {
    nameHint.textContent = !name.value ? ''
      : !validName(name.value) ? "letters, digits, '.', '_' or '-'"
      : name.edited ? 'edited' : source ? `from ${source}` : '';
    nameHint.classList.toggle('error', !!name.value && !validName(name.value));
  }
  function drawFolder() {
    const p = parent && name.value ? joinPath(parent, name.value) : parent;
    folderShown.textContent = p || 'none';
    folderShown.title = p;
    folderShown.classList.toggle('empty', !p);
  }
  drawFolder();

  const formHost = el('div', 'imp-form');
  const objectLabel = el('div', 'start-label', 'Object');
  const waiting = () => { formHost.replaceChildren(); objectLabel.hidden = true; };
  waiting();

  const rest = el('div', 'create-rest');
  rest.hidden = true;
  rest.append(el('div', 'start-label', 'Dataset'), dirRow,
    el('div', 'start-label', 'Project'), grid, objectLabel, formHost);
  const head = el('div', 'start-head');
  head.append(button('\u2190 Cancel', cancel, 'start-link'));
  host.replaceChildren(head, el('div', 'start-label', 'Technology'), tech, rest);

  async function detect() {
    if (!platform || !dir) return;
    const n = ++seq;
    say('reading the dataset\u2026');
    try {
      const r = await askR('import_name', { platform, dir });
      if (n !== seq) return;
      source = r.source ?? '';
      name = fill(name, r.name);
      desc = fill(desc, r.description);
      if (!parentPicked) parent = r.parent ?? '';
      nameIn.value = name.value;
      descIn.value = desc.value;
      details.replaceChildren(...detailRows(r.details).map(([k, v]) => {
        const c = el('span', 'imp-chip');
        c.append(el('span', 'imp-chip-k', k), ' ' + v);
        return c;
      }));
      drawName();
      drawFolder();
    } catch (e: any) {
      if (n === seq) say(e.message, true);
      return;
    }
    objectLabel.hidden = false;
    formHost.replaceChildren(el('div', 'start-sub', 'detecting\u2026'));
    root.classList.add('busy');
    try {
      const form: ImportForm = await askR('import_detect', { platform, dir });
      if (n !== seq) return;
      say('');
      refresh = drawImportForm(root, formHost, form, {
        project: () => ({ parent, name: name.value }),
        snapshot: () => ({ name: form.snapshot, description: desc.value.trim() }),
        blocked: () => blocked(state()),
        label: 'Create project',
        done: openSnapshot,
      }).refresh;
    } catch (e: any) {
      if (n !== seq) return;
      waiting();
      refresh = () => {};
      say(e.message, true);
    } finally {
      if (n === seq) root.classList.remove('busy');
    }
  }
}
