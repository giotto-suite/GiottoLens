// The Assistant section of the Preferences dialog (ui/preferences.ts), which
// the Assistant panel's "options" button opens too, and the panel itself the
// first time it is shown before the assistant can answer. It does what
// lens_assistant_setup() does in R: who answers (adr/0053), what is missing
// for it (an R package, the provider's app), the account, the model
// and the data notice. As other preferences, each choice is saved at once.
// Nothing is sent to a provider before its notice is accepted.
//
// Asks: `assistant_setup` (what R has for a provider, its app asked for the
// account), `assistant_install` (the R package, a job), `assistant_sign_in` (R sends
// the company's page, which opens in a tab of this browser, wherever R runs,
// and answers when the user is done), `assistant_pull` (Ollama downloads a
// model, told of in messages until it is over) and `assistant_configure`.
// @ts-ignore: plain JS module
import { askR, onMessage, sendToR } from '../core/comms.js';
import { prefs, prefIsSet, onPrefs, type PrefName } from '../core/prefs.ts';
import {
  emptySetup, fromSetup, fromPrompt, fromPull, pullText, showModels, type Setup, type SignInPrompt,
} from '../panels/assistant-model.ts';

const el = <K extends keyof HTMLElementTagNameMap>(tag: K, className = '', text = '') =>
  Object.assign(document.createElement(tag), { className, textContent: text });

const btn = (text: string, className: string, run: () => void, title = ''): HTMLButtonElement => {
  const b = el('button', `start-btn ${className}`, text) as HTMLButtonElement;
  b.type = 'button';
  b.title = title;
  b.addEventListener('click', run);
  return b;
};
const code = (s: string) => el('code', '', s);
const link = (href: string, text: string) => {
  const a = el('a', '', text) as HTMLAnchorElement;
  a.href = href;
  a.target = '_blank';
  a.rel = 'noopener noreferrer';
  return a;
};

// Shown until R answers: what it said last
let last: Setup = emptySetup();
let onPrompt: ((p: SignInPrompt) => void) | null = null;
let onPull: ((d: unknown) => void) | null = null;
onMessage('assistant_state', (d: { setup?: unknown }) => { if (d?.setup) last = fromSetup(d.setup); });
onMessage('assistant_sign_in', (d: unknown) => {
  const p = fromPrompt(d);
  if (p) onPrompt?.(p);
});
onMessage('assistant_pull', (d: unknown) => onPull?.(d));

// Models offered for download, with what they take; any other can be typed
const MODELS: [string, string][] = [
  ['qwen3.5:4b', '3.3 GB'], ['qwen3.5:9b', '6.6 GB'], ['gemma4', '6.6 GB'],
  ['gpt-oss:20b', '13.8 GB'], ['qwen3.8:27b', '17.7 GB'], ['qwen4:35b-a3b', '37 GB'],
];

/**
 * The section's content, drawn in `root` and kept across the dialog's redraws.
 * `load()` asks R, the first time the section is opened; `onDraw` runs after
 * each drawing; `destroy()` ends a sign-in under way.
 */
export function buildAssistantOptions(root: HTMLElement, onDraw?: () => void): { load(): void; destroy(): void } {
  let s = last;
  let loaded = false;
  // The provider picked, until R has saved it
  let picked: string | null = null;
  let busy: 'check' | 'install' | 'sign in' | 'save' | null = null;
  // Each question's number: the answer to one left behind is dropped
  let asked = 0;
  let pending = false;
  let problem = '';
  // Signing in: the page's link and code once R has them, and the code the
  // page ended with, as typed so far
  let prompt: SignInPrompt | null = null;
  let typed = '';
  let sent = false;
  // The tab for it, opened by the click itself, as browsers want, and sent to
  // the page once R has its link; null when the browser blocked it
  let tab: Window | null = null;

  const endSignIn = (cancel: boolean) => {
    if (cancel && busy === 'sign in') askR('assistant_sign_in_cancel', { provider: s.provider }).catch(() => {});
    // Still empty: the link never came
    if (!prompt) tab?.close();
    tab = prompt = null;
    typed = '';
    sent = false;
  };
  onPrompt = p => {
    if (busy !== 'sign in' || p.provider !== s.provider) return;
    prompt = p;
    if (tab) {
      tab.opener = null;
      tab.location.href = p.url;
    }
    draw();
  };

  // The model to download, as typed; and the row showing how far one is
  let wanted: string | null = null;
  let progress: { text: HTMLElement; bar: HTMLProgressElement } | null = null;
  onPull = d => {
    if (!s.local || !loaded) return;
    if ((d as { over?: boolean })?.over) return void (pending || check());
    s = { ...s, pull: fromPull(d) };
    if (progress && s.pull) {
      progress.text.textContent = `${s.pull.model}: ${pullText(s.pull)}`;
      if (s.pull.total) progress.bar.value = s.pull.completed / s.pull.total;
    } else if (!pending) draw();
  };

  // Asks R `op` about `provider`; its answer is what is shown
  function ask(op: string, state: typeof busy, args: Record<string, unknown> = {}, failed = (m: string) => m): void {
    endSignIn(true);
    const n = ++asked;
    busy = state;
    pending = true;
    problem = '';
    const over = () => { endSignIn(false); busy = picked = null; pending = false; };
    askR(op, { provider: s.provider, ...args }).then((d: unknown) => {
      if (n !== asked) return;
      over();
      s = fromSetup(d);
      draw();
    }).catch((e: Error) => {
      if (n !== asked) return;
      over();
      problem = failed(e.message);
      draw();
    });
    draw();
  }
  const check = () => ask('assistant_setup', 'check');
  // The model or the notice: shown at once, and saved beside whatever else is
  // under way (a sign-in goes on)
  let saving = 0;
  function save(change: Partial<Pick<Setup, 'model' | 'accepted'>>, args: Record<string, unknown>): void {
    const was = s;
    s = { ...s, ...change };
    problem = '';
    saving++;
    draw();
    askR('assistant_configure', { provider: s.provider, ...args }).catch((e: Error) => {
      if (s.provider !== was.provider) return;
      s = { ...s, model: was.model, accepted: was.accepted };
      problem = e.message;
      draw();
    }).finally(() => { saving--; });
  }
  const signIn = () => {
    const w = window.open('', '_blank');
    ask('assistant_sign_in', 'sign in');
    tab = w;
  };
  const sendCode = () => {
    const n = asked;
    if (!typed.trim() || sent) return;
    sent = true;
    problem = '';
    draw();
    askR('assistant_sign_in_code', { provider: s.provider, code: typed.trim() }).catch((e: Error) => {
      if (n !== asked) return;
      sent = false;
      problem = e.message;
      draw();
    });
  };

  // A row as the other preferences have; `pref`: the one it sets, with a reset
  function row(name: string, label: string, content: (string | Node)[], pref?: PrefName): HTMLElement {
    const r = el('div', `pref-row${pref && prefIsSet(pref) ? ' pref-set' : ''}`);
    r.dataset.pref = name;
    const c = el('div', 'pref-ctl');
    c.append(...content);
    const rs = el('button', 'pref-reset', '↺') as HTMLButtonElement;
    rs.title = 'back to the default';
    rs.style.visibility = pref && prefIsSet(pref) ? 'visible' : 'hidden';
    if (pref) rs.addEventListener('click', () => sendToR('preferences_set', { reset: [pref] }));
    r.append(el('label', '', label), c, rs);
    return r;
  }
  const fixed = (r: HTMLElement, option: string) => r.append(el('div', 'pref-hint', `Set by option ${option} in R.`));

  // The sign-in's steps: the tab, the link, and the code to type there or the
  // box for the one it gives
  function steps(): (string | Node)[] {
    if (!prompt) return [el('div', '', 'Opening the sign-in page…')];
    const a = link(prompt.url, tab ? 'Alternatively, use this link' : 'Use this link to sign in');
    a.classList.add('asu-sign-in-page');
    const alt = el('div');
    alt.append(a);
    const out: Node[] = [el('div', '', tab ? `A tab was opened in your browser to sign in to ${s.label}.`
      : 'Your browser blocked the sign-in tab.'), alt];
    if (prompt.code) {
      const c = el('div', 'asu-sign-in-code');
      c.append('Enter this code there: ', code(prompt.code));
      out.push(c);
    }
    if (prompt.paste) {
      const f = el('div', 'asu-sign-in-paste');
      const i = el('input', 'ctl-input') as HTMLInputElement;
      Object.assign(i, { type: 'text', placeholder: 'Paste the code it gives you', autocomplete: 'off',
        spellcheck: false, value: typed, disabled: sent });
      i.addEventListener('input', () => { typed = i.value; });
      i.addEventListener('keydown', e => { if (e.key === 'Enter') sendCode(); });
      const b = btn(sent ? 'checking…' : 'submit', '', sendCode);
      b.disabled = sent;
      f.append(i, b);
      out.push(f);
    }
    return out;
  }

  function account(): (string | Node)[] {
    if (busy === 'sign in') return [...steps(),
      btn('cancel', 'asu-sign-in-cancel', () => { asked++; endSignIn(true); busy = null; pending = false; draw(); })];
    if (s.signed_in === true) return [s.account ? `Signed in as ${s.account}`
      : s.auth_method ? `Signed in (${s.auth_method})` : 'Signed in'];
    if (busy === 'check') return ['Checking…'];
    if (s.signs_in) {
      const b = btn('sign in', 'asu-sign-in', signIn, `lens_assistant_setup(provider = "${s.provider}", sign_in = "link")`);
      b.disabled = busy !== null;
      return [el('span', '', 'Not signed in'), b];
    }
    // Claude Code signs in from a terminal, and cannot always say
    const how = el('div');
    how.append(s.signed_in === false ? 'Not signed in. ' : 'Claude Code could not say whether it is signed in. ',
      'In a terminal, run ', code(s.sign_in), ', or set an API key in R: ', code('Sys.setenv(ANTHROPIC_API_KEY = "...")'));
    return [how, btn('check again', 'asu-check', check)];
  }

  function draw(): void {
    const rows: HTMLElement[] = [];
    progress = null;

    // ── Who answers
    const who = el('select', 'ctl-select') as HTMLSelectElement;
    for (const p of s.providers) who.append(new Option(p.label, p.id));
    who.value = picked ?? s.provider;
    who.disabled = s.provider_fixed || busy === 'install' || busy === 'save';
    who.addEventListener('change', () => {
      endSignIn(true);
      busy = null;
      picked = who.value;
      ask('assistant_configure', 'save', { provider: who.value });
    });
    rows.push(row('assistant_provider', 'Provider', [who], 'assistant_provider'));
    if (s.provider_fixed) fixed(rows[rows.length - 1], 'GiottoLens.assistant_provider');

    // ── Only what is missing for it
    if (loaded && busy !== 'save') {
      if (!s.package_ok) {
        const b = btn(busy === 'install' ? 'installing…' : 'install', 'asu-install',
          () => ask('assistant_install', 'install', {},
            m => `${s.package} could not be installed: ${m}. In R: install.packages("${s.package}")`),
          'lens_assistant_setup(install = TRUE)');
        b.disabled = busy !== null;
        rows.push(row('package', `${s.package} R package`, [el('span', 'asu-missing', 'Not installed'), b]));
      }
      if (!s.cli || !s.new_enough) {
        const site = s.url ? link(s.url, s.url.replace(/^https:\/\//, '')) : s.command;
        const d = el('div', 'asu-missing');
        d.append(s.cli ? `Version ${s.version ?? 'unknown'}; ${s.min_version} or later is needed: ` : 'Not installed. Install it from ', site);
        const at = el('div', 'pref-hint');
        at.append('Installed elsewhere: ', code(`options(${s.option} = "/path/to/${s.command}")`));
        const b = btn(busy === 'check' ? 'checking…' : 'check again', 'asu-check', check);
        b.disabled = busy !== null;
        rows.push(row('cli', s.cli_name, s.cli || s.local ? [d, b] : [d, at, b]));
      } else if (s.local) rows.push(...ollama());
      else {
        rows.push(row('account', 'Account', account()));
        // ── The model, once signed in
        if (showModels(s, busy === 'check')) rows.push(models());
        rows.push(notice());
      }
    } else if (busy) rows.push(row('account', 'Account', ['Checking…']));
    if (problem) rows.push(row('problem', '', [el('div', 'asu-problem', problem)]));
    root.replaceChildren(...rows);
    onDraw?.();
  }

  // Ollama: running, with a model that can use the viewer's tools
  function ollama(): HTMLElement[] {
    const again = (...what: (string | Node)[]) => {
      const d = el('div', 'asu-missing');
      d.append(...what);
      const b = btn(busy === 'check' ? 'checking…' : 'check again', 'asu-check', check);
      b.disabled = busy !== null;
      return [d, b];
    };
    if (!s.running) return [row('cli', s.cli_name,
      again('Not running. Open the Ollama app, or in a terminal run ', code('ollama serve')))];
    return [s.models.length ? models()
      : row('assistant_model', 'Model', [el('span', 'asu-missing', 'None installed that can use tools')]),
    download(),
    row('data', 'Your data', ['Stays on the computer running R'])];
  }

  // Ollama downloads a model: how far it is, or which one to get
  function download(): HTMLElement {
    if (s.pull && !s.pull.error) {
      const text = el('div', '', `${s.pull.model}: ${pullText(s.pull)}`);
      const bar = el('progress', 'asu-progress') as HTMLProgressElement;
      if (s.pull.total) bar.value = s.pull.completed / s.pull.total;
      progress = { text, bar };
      return row('pull', 'Download a model', [text, bar, btn('cancel', 'asu-pull-cancel', () => ask('assistant_pull_cancel', null))]);
    }
    const i = el('input', 'ctl-input') as HTMLInputElement;
    Object.assign(i, { type: 'text', placeholder: 'name', autocomplete: 'off', spellcheck: false,
      value: wanted ?? (s.models.length ? '' : MODELS[0][0]) });
    const list = el('datalist');
    list.id = 'asu-pull-models';
    for (const [name, size] of MODELS) if (!s.models.some(m => m.id.replace(/:latest$/, '') === name))
      list.append(Object.assign(new Option(size, name), { label: size }));
    i.setAttribute('list', list.id);
    const go = () => {
      if (!i.value.trim() || busy) return;
      wanted = null;
      ask('assistant_pull', 'save', { model: i.value.trim() });
    };
    i.addEventListener('input', () => { wanted = i.value; });
    i.addEventListener('keydown', e => { if (e.key === 'Enter') go(); });
    const b = btn('download', 'asu-pull', go, 'lens_assistant_setup(provider = "ollama", pull = )');
    b.disabled = busy !== null;
    const f = el('div', 'asu-sign-in-paste');
    f.append(i, list, b);
    const out: Node[] = [f];
    if (s.pull?.error) out.push(el('div', 'asu-problem', `${s.pull.model}: ${s.pull.error}`));
    const all = el('div', 'pref-hint');
    all.append(link('https://ollama.com/search?c=tools', 'all models'));
    out.push(all);
    return row('pull', 'Download a model', out);
  }

  function models(): HTMLElement {
    const m = el('select', 'ctl-select') as HTMLSelectElement;
    // "" is the app's own choice; a model saved that it no longer lists is kept
    const all = s.provider === 'claude' || s.local ? [...s.models] : [{ id: '', label: 'Default', about: '' }, ...s.models];
    // Ollama's own choice is the first
    const chosen = s.local && !s.model ? all[0].id : s.model;
    if (!all.some(x => x.id === chosen)) all.push({ id: chosen, label: chosen, about: s.local ? 'Not installed' : '' });
    for (const x of all) m.append(new Option(x.label, x.id));
    m.value = chosen;
    m.disabled = s.model_fixed;
    m.addEventListener('change', () => save({ model: m.value }, { model: m.value }));
    const pref = (s.provider === 'claude' ? 'assistant_model' : `assistant_model_${s.provider}`) as PrefName;
    const r = row('assistant_model', 'Model', [m], pref);
    const about = all.find(x => x.id === chosen)?.about;
    if (s.model_fixed) fixed(r, 'GiottoLens.assistant_model');
    else if (about) r.append(el('div', 'pref-hint', about));
    return r;
  }

  // The data notice: in full until accepted, then its first line, to open
  function notice(): HTMLElement {
    const box = el('details', 'asu-notice') as HTMLDetailsElement;
    box.open = !s.accepted;
    box.append(el('summary', '', s.notice[0] ?? ''), ...s.notice.slice(1).map(p => el('p', '', p)));
    const ack = el('label', 'asu-accept');
    const cb = el('input', 'pref-check') as HTMLInputElement;
    cb.type = 'checkbox';
    cb.checked = s.accepted;
    cb.addEventListener('change', () => save({ accepted: cb.checked }, { accept: cb.checked }));
    ack.append(cb, el('span', '', `I understand that what the assistant sees is sent to ${s.company}.`));
    return row('assistant_accepted', 'Your data', [box, ack]);
  }

  // Changed from R, another window or a reset button
  const off = onPrefs((now, was) => {
    const changed = (Object.keys(now) as PrefName[]).some(k => k.startsWith('assistant_') && now[k] !== was[k]);
    if (!changed || !loaded || pending || saving) return;
    ask('assistant_setup', 'check', { provider: s.provider_fixed ? s.provider : prefs().assistant_provider });
  });
  draw();
  return {
    load() {
      if (loaded) return;
      loaded = true;
      check();
    },
    destroy() {
      endSignIn(true);
      asked++;
      onPrompt = onPull = null;
      off();
    },
  };
}
