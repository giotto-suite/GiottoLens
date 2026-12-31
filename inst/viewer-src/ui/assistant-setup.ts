// The assistant's setup (adr/0051): a dialog over the page, as the
// Preferences dialog is, that the Assistant panel opens the first time it is
// shown before the assistant is set up, and from its "setup" button after.
// What lens_assistant_setup() does in R: it shows what R has (processx, the
// Claude Code CLI and whether it is signed in), installs processx (askR
// `assistant_install`, a job), picks the model and asks the user to accept
// the data notice (`assistant_configure`). Nothing is sent to Claude before
// the notice is accepted.
// @ts-ignore: plain JS module
import { askR } from '../core/comms.js';
import { fromSetup, setupMissing, type Setup } from '../panels/assistant-model.ts';

const el = <K extends keyof HTMLElementTagNameMap>(tag: K, className = '', text = '') =>
  Object.assign(document.createElement(tag), { className, textContent: text });

const btn = (text: string, className = 'start-btn'): HTMLButtonElement => {
  const b = el('button', className, text) as HTMLButtonElement;
  b.type = 'button';
  return b;
};

let openClose: (() => void) | null = null;

/** Whether the setup dialog is open */
export const assistantSetupOpen = (): boolean => openClose !== null;

/**
 * Opens the setup dialog with what R last said (`setup`), and asks R again,
 * with the CLI's sign-in. `onDone` runs after Start saved the choices.
 */
export function openAssistantSetup(setup: Setup, onDone?: () => void): void {
  if (openClose) return;
  let s = setup;
  let model = s.model;
  let accept = s.accepted;
  let busy: 'check' | 'install' | 'save' | null = 'check';
  let problem = '';

  const overlay = el('div', 'start-overlay');
  const box = el('div', 'start asu-dialog');
  box.dataset.panel = 'assistant-setup';
  const x = btn('×', 'start-close');
  x.title = 'close';
  const body = el('div', 'asu-body');
  box.append(x, el('div', 'start-title', 'Set up the assistant'), body);
  overlay.append(box);

  // An install or a save under way keeps it open; a check does not
  const held = () => busy === 'install' || busy === 'save';
  const close = () => {
    window.removeEventListener('keydown', onKey, true);
    overlay.remove();
    openClose = null;
  };
  const onKey = (e: KeyboardEvent) => {
    if (e.key === 'Escape' && !held()) { e.stopPropagation(); close(); }
  };
  x.addEventListener('click', () => { if (!held()) close(); });
  overlay.addEventListener('mousedown', e => { if (e.target === overlay && !held()) close(); });
  window.addEventListener('keydown', onKey, true);
  openClose = close;

  function check(): void {
    busy = 'check';
    draw();
    askR('assistant_setup', {}).then((d: unknown) => {
      s = fromSetup(d);
      if (s.model_fixed) model = s.model;
      busy = null;
      draw();
    }).catch((e: Error) => { busy = null; problem = e.message; draw(); });
  }

  function install(): void {
    busy = 'install';
    problem = '';
    draw();
    askR('assistant_install', {}).then((d: unknown) => {
      s = fromSetup(d);
      busy = null;
      draw();
    }).catch((e: Error) => {
      busy = null;
      problem = `processx could not be installed: ${e.message}. In R: install.packages("processx")`;
      draw();
    });
  }

  function save(): void {
    busy = 'save';
    problem = '';
    draw();
    askR('assistant_configure', { model, accept }).then((d: unknown) => {
      s = fromSetup(d);
      busy = null;
      close();
      if (s.ready) onDone?.();
    }).catch((e: Error) => { busy = null; problem = e.message; draw(); });
  }

  // A requirement: a mark, what it is, its state and what to do
  function row(ok: boolean | null, title: string, detail: (string | Node)[], action?: HTMLElement): HTMLElement {
    const r = el('div', `asu-req ${ok === true ? 'ok' : ok === false ? 'missing' : 'unknown'}`);
    r.append(el('span', 'asu-mark', ok === true ? '✓' : ok === false ? '✕' : '?'));
    const t = el('div', 'asu-req-text');
    t.append(el('div', 'asu-req-title', title));
    const d = el('div', 'asu-req-detail');
    d.append(...detail);
    t.append(d);
    r.append(t);
    if (action) r.append(action);
    return r;
  }
  const code = (s: string) => el('code', '', s);
  const link = (href: string, text: string) => {
    const a = el('a', '', text) as HTMLAnchorElement;
    a.href = href;
    a.target = '_blank';
    a.rel = 'noopener noreferrer';
    return a;
  };

  function draw(): void {
    body.replaceChildren();
    box.classList.toggle('busy', busy === 'save');

    // ── What it needs
    body.append(el('div', 'start-label', 'What it needs'));
    let inst: HTMLElement | undefined;
    if (!s.processx) {
      const b = btn(busy === 'install' ? 'installing…' : 'install');
      b.classList.add('asu-install');
      b.disabled = busy !== null;
      b.title = 'install.packages("processx") (lens_assistant_setup(install = TRUE))';
      b.addEventListener('click', install);
      inst = b;
    }
    body.append(row(s.processx, 'processx R package',
      s.processx ? ['installed']
        : busy === 'install' ? ['installing from CRAN; this takes a minute (the jobs button shows it)']
        : ['not installed'], inst));
    body.append(row(s.cli ? true : busy === 'check' ? null : false, 'Claude Code CLI',
      s.cli ? [code(s.cli), s.version ? ` (${s.version})` : '']
        : busy === 'check' ? ['looking…']
        : ['not found. Install it (', link('https://claude.com/claude-code', 'claude.com/claude-code'),
          '), then check again. If it is installed in a place R does not look, give its path in R: ',
          code('options(GiottoLens.claude_bin = "/path/to/claude")')]));
    if (s.cli) {
      body.append(row(busy === 'check' ? null : s.signed_in, 'Signed in',
        busy === 'check' ? ['asking Claude Code…']
          : s.signed_in === true ? [s.auth_method ? `yes (${s.auth_method})` : 'yes']
          : s.signed_in === false ? ['not yet. Open a terminal and run ', code('claude auth login'),
            ', or set an API key in R: ', code('Sys.setenv(ANTHROPIC_API_KEY = "...")'),
            ' (or in ~/.Renviron). Then check again.']
          : ['Claude Code could not say. With an API key or a cloud provider this is expected; ' +
            'if the first message says it is not signed in, run ', code('claude auth login'), '.']));
    }
    const again = btn(busy === 'check' ? 'checking…' : 'check again', 'start-link');
    again.disabled = busy !== null;
    again.addEventListener('click', check);
    body.append(again);

    // ── Model
    body.append(el('div', 'start-label', 'Model'));
    const models = el('div', 'asu-models');
    for (const m of s.models) {
      const lab = el('label', `asu-model${m.id === model ? ' picked' : ''}`);
      const r = el('input') as HTMLInputElement;
      r.type = 'radio';
      r.name = 'asu-model';
      r.value = m.id;
      r.checked = m.id === model;
      r.disabled = s.model_fixed || busy === 'save';
      r.addEventListener('change', () => { model = m.id; draw(); });
      const t = el('span', 'asu-model-text');
      t.append(el('span', 'asu-model-name', m.label), el('span', 'asu-model-about', m.about));
      lab.append(r, t);
      models.append(lab);
    }
    body.append(models);
    if (s.model_fixed) body.append(el('p', 'asu-note', `Set by option GiottoLens.assistant_model ("${s.model}") in R.`));

    // ── The data notice
    body.append(el('div', 'start-label', 'Your data'));
    const notice = el('div', 'asu-notice');
    s.notice.forEach((p, i) => notice.append(el('p', i === 0 ? 'asu-notice-head' : '', p)));
    const ack = el('label', 'asu-accept');
    const cb = el('input') as HTMLInputElement;
    cb.type = 'checkbox';
    cb.checked = accept;
    cb.disabled = busy === 'save';
    cb.addEventListener('change', () => { accept = cb.checked; draw(); });
    ack.append(cb, el('span', '', 'I understand that what the assistant sees is sent to Anthropic.'));
    notice.append(ack);
    body.append(notice);

    // ── Start
    const missing = setupMissing(s, accept);
    const foot = el('div', 'asu-foot');
    const left = el('div', 'asu-foot-text');
    if (problem) left.append(el('span', 'asu-problem', problem));
    else if (missing.length) left.append(el('span', '', `Still needed: ${missing.join(', ')}.`));
    left.append(el('span', 'asu-r', `In R: lens_assistant_setup(model = "${model}", accept = ${accept ? 'TRUE' : 'FALSE'})`));
    const start = btn(s.accepted ? 'save' : 'start');
    start.classList.add('asu-start');
    // Withdrawing the notice is a save too
    start.disabled = busy !== null || (accept && missing.length > 0) || (!accept && !s.accepted);
    start.addEventListener('click', save);
    foot.append(left, start);
    body.append(foot);
  }

  draw();
  document.body.append(overlay);
  check();
}

/** Closes the setup dialog (tests, and a page leaving the object) */
export function closeAssistantSetup(): void { openClose?.(); }
