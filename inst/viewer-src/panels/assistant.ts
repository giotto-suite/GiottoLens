// The Assistant panel (adr/0051): a conversation with Claude, ChatGPT or Gemini about the object
// shown, in the left tray (panels/drawer.ts). The model acts on the viewer through
// R: what is typed here goes to R (`assistant_send`), which runs the model and its
// tool calls, and the viewer changes as it would from viewer$color_by() and
// the like. The conversation is R's (viewer$chat() adds to the same one); the
// page shows what R sends (panels/assistant-model.ts). Each tool call shows
// the R code it ran. Each conversation is saved by R as it goes (adr/0052):
// "chats" lists the saved ones (askR `chats`), opens one read-only (`chat`)
// and deletes (`chat_delete`), as viewer$chats(), chat_history(id) and
// chat_delete(id) do.
import { createIcons, icons } from 'lucide';
// @ts-ignore: plain JS module
import { onMessage, sendToR, askR } from '../core/comms.js';
import type { DrawerCtx, DrawerHandle } from './drawer.ts';
import {
  emptyConversation, fromState, withTurn, pending, toolLabel, parseMarkdown,
  fromChatList, fromSavedChat, chatWhen,
  type Conversation, type Turn, type Part, type Inline, type Block, type ChatList, type SavedChat,
  modelName,
} from './assistant-model.ts';
import { openAssistantSetup } from '../ui/assistant-setup.ts';

// The conversation, kept from page load: R sends it on ready, before the
// panel is first opened
let conv: Conversation = emptyConversation();
const listeners = new Set<(full: boolean, index?: number) => void>();

export function initAssistant(): void {
  onMessage('assistant_state', (d: Partial<Conversation>) => {
    conv = fromState(d);
    haveState = true;
    for (const f of listeners) f(true);
  });
  onMessage('assistant_turn', (d: { index: number; turn: Turn; busy?: boolean; model?: string | null }) => {
    const next = withTurn(conv, d);
    if (next === conv) return;
    conv = next;
    for (const f of listeners) f(false, d.index - 1);
  });
}
export const assistantConversation = (): Conversation => conv;

// The setup dialog opens by itself once a page load, the first time the
// panel is shown while the assistant is not set up
let setupOffered = false;
let haveState = false;   // R's first assistant_state has come

const SUGGESTIONS = [
  'What metadata does this object have?',
  'Colour the cells by cluster',
  'Select the largest cluster and zoom to it',
];

const el = <K extends keyof HTMLElementTagNameMap>(tag: K, className = '', text = '') =>
  Object.assign(document.createElement(tag), { className, textContent: text });

function inlineNodes(parent: HTMLElement, inl: Inline[]): void {
  for (const x of inl) {
    if (x.t === 'text') parent.append(document.createTextNode(x.s));
    else parent.append(el(x.t === 'code' ? 'code' : x.t === 'bold' ? 'strong' : 'em', '', x.s));
  }
}
function blockNodes(parent: HTMLElement, blocks: Block[]): void {
  for (const b of blocks) {
    if (b.t === 'code') { const pre = el('pre', 'as-pre'); pre.append(el('code', '', b.s)); parent.append(pre); }
    else if (b.t === 'table') {
      const table = el('table', 'as-table');
      const tr = el('tr');
      for (const c of b.head) { const th = el('th'); inlineNodes(th, c); tr.append(th); }
      table.append(tr);
      for (const r of b.rows) {
        const row = el('tr');
        for (const c of r) { const td = el('td'); inlineNodes(td, c); row.append(td); }
        table.append(row);
      }
      parent.append(table);
    }
    else if ('items' in b) {
      const list = el(b.t);
      for (const item of b.items) { const li = el('li'); inlineNodes(li, item); list.append(li); }
      parent.append(list);
    } else { const p = el(b.t === 'h' ? 'h4' : 'p'); inlineNodes(p, b.inl); parent.append(p); }
  }
}

function partNode(p: Part, busy: boolean): HTMLElement {
  if (p.type === 'text') {
    const d = el('div', 'as-text');
    blockNodes(d, parseMarkdown(p.text));
    return d;
  }
  const d = el('details', 'as-tool');
  const running = p.result == null && busy;
  d.classList.toggle('error', !!p.error);
  d.classList.toggle('running', running);
  const sum = el('summary');
  const mark = el('span', 'as-tool-mark', running ? '⋯' : p.error ? '✕' : '✓');
  sum.append(mark, el('span', 'as-tool-label', toolLabel(p)));
  d.append(sum);
  if (p.code) { const pre = el('pre', 'as-pre as-code'); pre.append(el('code', '', p.code)); d.append(pre); }
  if (p.result) d.append(el('pre', 'as-pre as-result', p.result));
  return d;
}

function turnNode(t: Turn, last: boolean, busy: boolean): HTMLElement {
  if (t.role === 'user') {
    const d = el('div', 'as-user', t.text);
    if (t.from === 'r') d.title = 'typed in R: viewer$chat()';
    return d;
  }
  const d = el('div', 'as-reply');
  for (const p of t.parts) d.append(partNode(p, last && busy));
  if (last && busy && !t.done) d.append(el('div', 'as-typing', '•••'));
  if (t.error) d.append(el('div', 'as-error', t.error));
  return d;
}

export function createAssistantPanel(body: HTMLElement, ctx: DrawerCtx): DrawerHandle {
  const root = el('div', 'as-root');
  const log = el('div', 'as-log');
  const empty = el('div', 'as-empty');
  const form = el('form', 'as-form');
  const input = el('textarea', 'as-input') as HTMLTextAreaElement;
  input.rows = 2;
  const go = el('button', 'as-go') as HTMLButtonElement;
  go.type = 'submit';
  const foot = el('div', 'as-foot');
  const model = el('span', 'as-model');
  const reset = el('button', 'as-reset', 'new chat') as HTMLButtonElement;
  reset.type = 'button';
  reset.title = 'start a new conversation; this one stays saved (viewer$chat_reset())';
  const history = el('button', 'as-history', 'chats') as HTMLButtonElement;
  history.type = 'button';
  history.title = 'saved conversations (viewer$chats())';
  const unsaved = el('span', 'as-unsaved', 'not saved');
  const setupBtn = el('button', 'as-setup', 'setup') as HTMLButtonElement;
  setupBtn.type = 'button';
  setupBtn.title = 'who answers, the model, the data notice and what the assistant needs (lens_assistant_setup())';
  const openSetup = () => openAssistantSetup(conv.setup, () => { if (view === 'live') input.focus(); });
  setupBtn.addEventListener('click', openSetup);
  const actions = el('span', 'as-actions');
  actions.append(unsaved, setupBtn, history, reset);
  foot.append(model, actions);
  form.append(input, go);
  // Above the log in the saved chats' views: back, and what is shown
  const head = el('div', 'as-head');
  root.append(head, log, empty, form, foot);
  body.append(root);

  // What the log shows: the conversation under way, the saved chats, or one of them
  let view: 'live' | 'list' | 'saved' = 'live';
  let viewSeq = 0;   // a late answer for a view left is dropped

  let nodes: HTMLElement[] = [];
  const nearBottom = () => log.scrollHeight - log.scrollTop - log.clientHeight < 40;
  const toBottom = () => { log.scrollTop = log.scrollHeight; };

  function setButton(): void {
    go.replaceChildren();
    const busy = conv.busy;
    go.title = busy ? 'stop the answer' : 'send';
    go.classList.toggle('stop', busy);
    const i = document.createElement('i');
    i.dataset.lucide = busy ? 'square' : 'arrow-up';
    go.append(i);
    createIcons({ icons, root: go });
    go.disabled = !conv.available;
    input.disabled = !conv.available;
    input.placeholder = `Ask ${conv.setup.label}`;
  }
  function renderEmpty(): void {
    empty.replaceChildren();
    empty.style.display = conv.turns.length ? 'none' : '';
    if (conv.turns.length) return;
    if (!conv.setup.ready) {
      const b = el('button', 'start-btn as-setup-go', 'set up the assistant') as HTMLButtonElement;
      b.type = 'button';
      b.addEventListener('click', openSetup);
      empty.append(b);
      return;
    }
    if (!conv.available) {
      empty.append(el('p', 'as-why', `The assistant is not available: ${conv.why ?? 'R has not said why'}.`));
      return;
    }
    for (const s of SUGGESTIONS) {
      const b = el('button', 'as-suggest', s) as HTMLButtonElement;
      b.type = 'button';
      b.addEventListener('click', () => send(s));
      empty.append(b);
    }
  }
  function renderAll(): void {
    unsaved.style.display = conv.save_error ? '' : 'none';
    unsaved.title = conv.save_error ? `This chat could not be saved: ${conv.save_error}` : '';
    if (view !== 'live') { setButton(); return; }
    const stick = nearBottom();
    nodes = conv.turns.map((t, i) => turnNode(t, i === conv.turns.length - 1, conv.busy));
    log.replaceChildren(...nodes);
    if (conv.error && !pending(conv)) log.append(el('div', 'as-error', conv.error));
    renderEmpty();
    setButton();
    model.textContent = modelName(conv.model);
    if (stick) toBottom();
  }
  function renderTurn(i: number): void {
    if (view !== 'live') return;
    const stick = nearBottom();
    // Keep a tool call's details open across updates
    const open = new Set<number>();
    nodes[i]?.querySelectorAll('details').forEach((d, k) => { if ((d as HTMLDetailsElement).open) open.add(k); });
    const n = turnNode(conv.turns[i], i === conv.turns.length - 1, conv.busy);
    n.querySelectorAll('details').forEach((d, k) => { if (open.has(k)) (d as HTMLDetailsElement).open = true; });
    if (nodes[i]) nodes[i].replaceWith(n); else log.append(n);
    nodes[i] = n;
    setButton();
    if (conv.model) model.textContent = modelName(conv.model);
    if (stick) toBottom();
  }
  const onChange = (full: boolean, index?: number) => {
    if (!ctx.visible()) return;   // show() catches up
    if (full || index == null || index > nodes.length) renderAll(); else renderTurn(index);
    if (full) offerSetup();
  };
  listeners.add(onChange);

  function send(text: string): void {
    const t = text.trim();
    if (!t || conv.busy || !conv.available) return;
    sendToR('assistant_send', { text: t });
    input.value = '';
  }
  form.addEventListener('submit', e => {
    e.preventDefault();
    if (conv.busy) sendToR('assistant_cancel', {});
    else send(input.value);
  });
  input.addEventListener('keydown', e => {
    if (e.key === 'Enter' && !e.shiftKey && !e.isComposing) { e.preventDefault(); form.requestSubmit(); }
    // Keys typed here are not the viewer's shortcuts
    e.stopPropagation();
  });
  reset.addEventListener('click', () => { showLive(); sendToR('assistant_reset', {}); });
  history.addEventListener('click', () => (view === 'live' ? showList() : showLive()));

  function setView(v: typeof view): void {
    view = v;
    viewSeq++;
    root.classList.toggle('as-archive', v !== 'live');
    history.textContent = v === 'live' ? 'chats' : 'back';
    head.replaceChildren();
    head.style.display = v === 'live' ? 'none' : '';
  }
  function showLive(): void {
    setView('live');
    renderAll();
    toBottom();
    input.focus();
  }
  function headBar(title: string, sub: string, back: () => void): void {
    const b = el('button', 'as-back', '←') as HTMLButtonElement;
    b.type = 'button';
    b.title = 'back';
    b.addEventListener('click', back);
    const t = el('div', 'as-head-title');
    t.append(el('span', '', title));
    if (sub) t.append(el('span', 'as-head-sub', sub));
    head.replaceChildren(b, t);
  }
  function showList(): void {
    setView('list');
    const seq = viewSeq;
    headBar('Saved chats', '', showLive);
    empty.style.display = 'none';
    log.replaceChildren(el('div', 'as-hint', 'Loading…'));
    askR('chats', {}).then((d: unknown) => {
      if (seq === viewSeq) renderList(fromChatList(d));
    }).catch((e: Error) => {
      if (seq === viewSeq) log.replaceChildren(el('div', 'as-error', `Could not list the chats: ${e.message}`));
    });
  }
  function renderList(list: ChatList): void {
    log.replaceChildren();
    if (!list.chats.length) {
      log.append(el('p', 'as-hint', 'No saved chats yet. Each conversation is saved as it goes, with the project.'));
      return;
    }
    for (const c of list.chats) {
      const row = el('div', 'as-chat');
      const open = el('button', 'as-chat-open') as HTMLButtonElement;
      open.type = 'button';
      open.append(el('span', 'as-chat-title', c.title || '(untitled)'));
      const n = `${c.messages} message${c.messages === 1 ? '' : 's'}`;
      open.append(el('span', 'as-chat-sub', [chatWhen(c.updated), n, c.id === list.current ? 'current' : '']
        .filter(Boolean).join(' · ')));
      open.addEventListener('click', () => (c.id === list.current ? showLive() : showSaved(c.id)));
      const del = el('button', 'as-chat-del', '×') as HTMLButtonElement;
      del.type = 'button';
      del.title = `delete this chat (viewer$chat_delete("${c.id}"))`;
      del.addEventListener('click', () => {
        if (!confirm(`Delete the chat “${c.title || c.id}”? This cannot be undone.`)) return;
        const seq = viewSeq;
        askR('chat_delete', { id: c.id }).then((d: unknown) => {
          if (seq === viewSeq) renderList(fromChatList(d));
        }).catch((e: Error) => { if (seq === viewSeq) log.append(el('div', 'as-error', e.message)); });
      });
      row.append(open, del);
      log.append(row);
    }
  }
  function showSaved(id: string): void {
    setView('saved');
    const seq = viewSeq;
    headBar('Saved chat', '', showList);
    log.replaceChildren(el('div', 'as-hint', 'Loading…'));
    askR('chat', { id }).then((d: unknown) => {
      if (seq !== viewSeq) return;
      const c: SavedChat = fromSavedChat(d);
      headBar(c.title || '(untitled)', [chatWhen(c.updated), modelName(c.model)]
        .filter(Boolean).join(' · '), showList);
      log.replaceChildren(...c.turns.map(t => turnNode(t, false, false)));
      log.scrollTop = 0;
    }).catch((e: Error) => {
      if (seq === viewSeq) log.replaceChildren(el('div', 'as-error', `Could not open the chat: ${e.message}`));
    });
  }
  setView('live');

  // The first time it is shown before setup, the dialog opens by itself
  function offerSetup(): void {
    if (setupOffered || !haveState || conv.setup.ready || !ctx.visible()) return;
    setupOffered = true;
    openSetup();
  }
  renderAll();
  input.focus();
  offerSetup();
  return {
    show() { renderAll(); if (view === 'live') input.focus(); offerSetup(); },
    destroy() { listeners.delete(onChange); root.remove(); },
  };
}
