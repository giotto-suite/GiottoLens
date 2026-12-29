// The start page's new project form (adr/0036): the project's name, given
// only by the user, and its folder, then its datasets, one or several
// (ui/import-batch.ts), each with its technology told by R and its
// snapshot named from it. R gives the default folder when the first dataset
// is added (`import_name`). Create project imports the datasets
// one after another: the first into a new folder named for the project in
// the folder shown (`import_run` with `new_project`), the rest into it.
// @ts-ignore: plain JS module
import { askR } from '../core/comms.js';
import { statusOf } from './import.ts';
import { drawImportBatch } from './import-batch.ts';
import { cleanName, joinPath, projectBlocked, validName } from './create-model.ts';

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

// Draws the form in `host`. `cancel` closes it; `openSnapshot` opens a
// snapshot imported; `openProject` the project made.
export function showCreate(root: HTMLElement, host: HTMLElement, cancel: () => void,
  openSnapshot: (path: string, name: string, anchor: HTMLElement) => void,
  openProject?: (path: string) => void) {
  const say = statusOf(root);
  say('');
  let parent = '';
  let parentPicked = false;
  let name = '';
  let made = false;
  let busy = false;
  let refresh = () => {};
  // The folder read last: answers to earlier ones are dropped
  let seq = 0;

  // Project
  const grid = el('div', 'imp-grid imp-project');
  const nameIn = el('input', 'start-input create-name');
  nameIn.spellcheck = false;
  nameIn.autocomplete = 'off';
  const nameHint = el('div', 'start-sub create-hint');
  const nameCell = el('div', 'create-field');
  nameCell.append(nameIn, nameHint);
  nameIn.addEventListener('input', () => {
    name = nameIn.value.trim();
    drawName();
    drawFolder();
    refresh();
  });
  // Typed characters R does not take become '_' when the field is left
  nameIn.addEventListener('change', () => {
    const c = cleanName(nameIn.value);
    if (c !== nameIn.value) {
      nameIn.value = c;
      name = c;
      drawName();
      drawFolder();
      refresh();
    }
  });
  const folderShown = el('span', 'imp-path create-folder');
  const folderBtn = button('Folder…', async () => {
    try {
      const r = await askR('browse', { purpose: 'parent', from: parent });
      if (!r.path) return;
      parent = r.path;
      parentPicked = true;
      drawFolder();
      refresh();
    } catch (e: any) { say(e.message, true); }
  }, 'start-btn imp-choose');
  const folderCell = el('div', 'imp-cell');
  folderCell.append(folderShown, folderBtn);
  grid.append(el('label', 'imp-label', 'Name'), nameCell,
    el('label', 'imp-label', 'Project folder'), folderCell);

  // Only why R will not take the name
  function drawName() {
    const bad = !made && !!name && !validName(name);
    nameHint.textContent = bad ? "letters, digits, '.', '_' or '-'" : '';
    nameHint.classList.toggle('error', bad);
  }
  function drawFolder() {
    const p = parent && name ? joinPath(parent, name) : parent;
    folderShown.textContent = p || 'none';
    folderShown.title = p;
    folderShown.classList.toggle('empty', !p);
  }
  drawFolder();

  // The default folder, when the first dataset is added and none was picked
  async function readFolder(platform: string, dir: string) {
    const n = ++seq;
    try {
      const r = await askR('import_name', { platform, dir });
      if (n !== seq || made || parentPicked) return;
      parent = r.parent ?? '';
      drawFolder();
      refresh();
    } catch (e: any) {
      if (n === seq) say(e.message, true);
    }
  }

  // Datasets
  const datasets = el('div', 'ib-host');
  const head = el('div', 'start-head');
  head.append(button('← Cancel', () => { if (!busy) cancel(); }, 'start-link'));
  host.replaceChildren(head, el('div', 'start-label', 'Project'), grid,
    el('div', 'start-label', 'Datasets'), datasets);

  refresh = drawImportBatch(root, datasets, {
    project: () => ({ parent, name }),
    blocked: () => projectBlocked(name, parent),
    label: n => (n > 1 ? `Create project with ${n} datasets` : 'Create project'),
    added: (hit, first) => { if (first) readFolder(hit.platform, hit.dir); },
    done: openSnapshot,
    back: openProject ? () => openProject(joinPath(parent, name)) : undefined,
    backLabel: 'Open project',
    running: on => { busy = on; },
    // Made: its name and folder are kept
    created: () => {
      made = true;
      nameIn.disabled = true;
      folderBtn.disabled = true;
      drawName();
    },
  }).refresh;
}
