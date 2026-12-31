// The tools rail (adr/0023, adr/0027): the page's own controls, a column of
// icons fixed at the page's left edge, outside the dock, as the tray's rail is
// at the right. The actions on the selection are the selection panel's, in
// the tray (panels/selection.ts); the tools that act in one view stay in that
// view.
import { createIcons, icons } from 'lucide';
import { initProjectButton } from '../ui/start.ts';
import { jobsButton } from '../ui/jobs.ts';
import { infoButton } from '../ui/info.ts';
import { initPreferencesButton } from '../ui/preferences.ts';
import { askR } from '../core/comms.js';
import type { PanelHandle } from './dock.ts';
import { moduleList, setModule, moduleControls } from './modules.ts';
import { store } from '../core/store.ts';
import { state } from '../core/state.js';
import { railFlyout, type Flyout } from '../ui/flyout.ts';
import { createDataPanel } from './data.ts';
import { claimRail, releaseRail, railHolder, closeRailPopup } from '../ui/rail-popup.ts';
import { onEscape } from '../ui/escape.ts';
import { toggleDrawer, openDrawer, drawerAvailable, drawerHidden, onDrawerHidden } from './drawer.ts';

// The Data panel is a flyout from the rail, not a tray control: it fetches
// from the object, as opening a project or a save does, and its queue and
// pull outlast clicks elsewhere. Only with a giotto object shown (a catalog).
let dataFly: Flyout | null = null;
export function showData(): void { dataFly?.open(); }

export function initToolsRail(body: HTMLElement): PanelHandle {
  const off = new AbortController();
  const bar = document.createElement('div');
  bar.className = 'tools-bar';
  bar.innerHTML = `
    <button class="tool-btn" data-act="project" title="project: open a save, a snapshot or another project"><i data-lucide="folder-open"></i></button>
    <button class="tool-btn" data-act="info" title="about the object shown: its snapshot and what it holds (viewer$object_info())"><i data-lucide="info"></i></button>
    <button class="tool-btn" data-act="save" title="save the work in the viewer (viewer$save())"><i data-lucide="save"></i></button>
    <button class="tool-btn" data-act="data" title="data: pull what the object holds into the metadata (viewer$pull())"><i data-lucide="database"></i></button>
    <button class="tool-btn" data-act="analysis" title="workflow: run Giotto's steps on the object, in the left tray (viewer$workflow())"><i data-lucide="monitor-play"></i></button>
    <button class="tool-btn" data-act="assistant" title="assistant: ask Claude to show or find things, in the left tray (viewer$chat())"><i data-lucide="sparkles"></i></button>
    <button class="tool-btn" data-act="modules" title="modules: a mode for one task (registration)"><i data-lucide="blocks"></i></button>
    <button class="tool-btn jobs-btn" data-act="jobs" title="jobs"><i data-lucide="activity"></i></button>
    <button class="tool-btn" data-act="preferences" title="preferences: defaults for every viewer"><i data-lucide="settings"></i></button>`;
  body.append(bar);
  createIcons({ icons, root: bar });

  initProjectButton(bar.querySelector('[data-act=project]') as HTMLElement, off.signal);
  initPreferencesButton(bar.querySelector('[data-act=preferences]') as HTMLElement, off.signal);
  const dataBtn = bar.querySelector('[data-act=data]') as HTMLElement;
  if (state.cells && state.manifest?.catalog) dataFly = railFlyout(dataBtn, 'data', 'data', createDataPanel);
  else dataBtn.style.display = 'none';
  // The workflow and Assistant panels open in the left tray; a panel's button is
  // lit while it is shown, not while the panels toggle hides it (a click then
  // shows it again).
  // With a rail popup open over the drawer shown, a click on the button only
  // closes the popup, uncovering the drawer: the press that closes the popup
  // is not one that closes the drawer too. Noted on the window, ahead of the
  // popups' own outside-press listeners on the document
  const drawerBtns = (['analysis', 'assistant'] as const).map(id => {
    const btn = bar.querySelector(`[data-act=${id}]`) as HTMLElement;
    if (!drawerAvailable(id)) btn.style.display = 'none';
    let uncover = false;
    window.addEventListener('pointerdown', e => {
      uncover = btn.contains(e.target as Node) && !!railHolder()
        && openDrawer() === id && !drawerHidden();
    }, { capture: true, signal: off.signal });
    btn.addEventListener('click', () => {
      if (uncover) { uncover = false; closeRailPopup(); return; }
      toggleDrawer(id);
    });
    return { id, btn };
  });
  const lightDrawers = () => {
    for (const { id, btn } of drawerBtns)
      btn.classList.toggle('active', openDrawer() === id && !drawerHidden());
  };
  const offDrawer = store.subscribe(s => s.drawer, lightDrawers, { fireImmediately: true });
  const offHidden = onDrawerHidden(lightDrawers);
  const mods = bar.querySelector('[data-act=modules]') as HTMLElement;
  // Lit while its menu is open or a module of the menu is on
  const lightModules = () => mods.classList.toggle('active',
    !!closeModulesMenu || moduleList().some(m => m.on && m.listed));
  mods.addEventListener('click', () => {
    if (closeModulesMenu) closeModulesMenu(); else openModulesMenu(mods, lightModules);
    lightModules();
  });
  const offModule = store.subscribe(s => s.module, lightModules, { fireImmediately: true });
  // Jobs R runs for the page, and cancelling them (ui/jobs.ts)
  const offJobs = jobsButton(bar.querySelector('[data-act=jobs]') as HTMLElement);
  const closeInfo = infoButton(bar.querySelector('[data-act=info]') as HTMLElement);
  const closeSave = saveForm(bar.querySelector('[data-act=save]') as HTMLElement);

  return { destroy() { off.abort(); closeModulesMenu?.(); closeSave(); offJobs(); closeInfo(); offModule(); offDrawer(); offHidden(); dataFly?.destroy(); dataFly = null; } };
}

// Save the viewer's work (adr/0026): a name and a description, beside the
// button. R saves it; a name taken asks again before replacing that save.
// Its button, Escape or another of the rail's popups opening closes it.
function saveForm(button: HTMLElement): () => void {
  const form = document.createElement('form');
  form.className = 'meta-sel-panel save-panel';
  form.innerHTML = `
    <div class="meta-sel-row">
      <input class="save-name" type="text" placeholder="name" autocomplete="off" spellcheck="false"
        pattern="[A-Za-z0-9_\\-]{1,64}" title="letters, digits, _ and -">
    </div>
    <div class="meta-sel-row">
      <input class="save-desc" type="text" placeholder="description (optional)" autocomplete="off">
      <button class="meta-sel-apply save-go" type="submit">save</button>
    </div>
    <div class="save-status"></div>`;
  button.ownerDocument.body.append(form);
  const $ = <T extends HTMLElement>(cls: string) => form.querySelector(cls) as T;
  const name = $<HTMLInputElement>('.save-name');
  const status = $<HTMLElement>('.save-status');
  const go = $<HTMLButtonElement>('.save-go');
  let replace = '';
  const reset = () => { replace = ''; go.textContent = 'save'; };
  name.addEventListener('input', reset);
  let offEsc = () => {};
  const close = () => {
    form.classList.remove('visible');
    button.classList.remove('active');
    releaseRail(close);
    offEsc();
  };
  button.addEventListener('click', () => {
    if (form.classList.contains('visible')) { close(); return; }
    claimRail(close);
    form.classList.add('visible');
    button.classList.add('active');
    offEsc = onEscape(close, form);
    const r = button.getBoundingClientRect();
    Object.assign(form.style, { left: `${r.right + 6}px`, top: `${r.top}px` });
    status.textContent = '';
    status.classList.remove('error');
    reset();
    name.focus();
  });
  form.addEventListener('submit', async ev => {
    ev.preventDefault();
    const n = name.value.trim();
    if (!n) return;
    status.classList.remove('error');
    status.textContent = 'saving…';
    go.disabled = true;
    try {
      const res = await askR('save', { name: n, description: $<HTMLInputElement>('.save-desc').value,
        overwrite: replace === n });
      status.textContent = `saved ${res.save}`;
      reset();
    } catch (e: any) {
      if (e.code === 'exists') {
        replace = n;
        go.textContent = 'replace';
        status.textContent = `${e.message}: save again to replace it`;
      } else {
        status.textContent = e.message;
        status.classList.add('error');
      }
    } finally {
      go.disabled = false;
    }
  });
  return () => { close(); form.remove(); };
}

// The modules button's menu: modes for one task (panels/modules.ts), the one
// on ticked; picking it leaves it, picking another enters that one. The button
// clicked again, a click elsewhere or Escape closes it.
let closeModulesMenu: (() => void) | null = null;
function openModulesMenu(anchor: HTMLElement, onClose: () => void): void {
  const doc = anchor.ownerDocument;
  doc.querySelectorAll('.dock-menu.open').forEach(m => m.classList.remove('open'));
  const menu = Object.assign(doc.createElement('div'), { className: 'dock-menu open dock-menu-float modules-menu' });
  const r = anchor.getBoundingClientRect();
  Object.assign(menu.style, { left: `${r.right + 4}px`, top: `${r.top}px`, right: 'auto' });
  // A click anywhere else closes it; the button's own click toggles it
  const onDoc = (e: Event) => { if (!anchor.contains(e.target as Node)) close(); };
  const close = () => {
    watch.disconnect();
    menu.remove();
    doc.removeEventListener('click', onDoc);
    closeModulesMenu = null;
    releaseRail(close);
    offEsc();
    onClose();
  };
  closeModulesMenu = close;
  claimRail(close);
  const offEsc = onEscape(close, menu);
  // Another menu opening closes this one by taking its class
  const watch = new MutationObserver(() => { if (!menu.classList.contains('open')) close(); });
  watch.observe(menu, { attributes: true, attributeFilter: ['class'] });
  menu.append(...moduleList().filter(m => m.listed).map(m => {
    const item = Object.assign(doc.createElement('button'), {
      textContent: `${m.on ? '\u2713' : '\u2003'} ${m.label}`, disabled: !m.available,
      title: !m.available ? `${m.label} needs ${m.needs}` : m.on ? `leave ${m.label}` : `${m.label}: its controls and view alone` });
    item.dataset.module = m.id;
    item.dataset.controls = moduleControls(m.id).join(' ');
    item.addEventListener('click', () => { close(); setModule(m.on ? null : m.id); });
    return item;
  }));
  doc.body.append(menu);
  doc.addEventListener('click', onDoc);
}
