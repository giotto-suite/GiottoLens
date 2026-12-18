// A flyout from a tools rail button: a panel beside the rail, over the dock,
// for work that takes a while (the Data panel's queue and its pull, a job R
// runs). Its button, its ×, Escape, a click anywhere outside it or another of
// the rail's popups (ui/rail-popup.ts) closes it, and it keeps its contents
// while closed: built the first time it opens, caught up in show() when it
// opens again, so a queue or a pull outlasts it.
import type { PanelHandle } from '../panels/dock.ts';
import { claimRail, releaseRail } from './rail-popup.ts';
import { onEscape } from './escape.ts';

export interface Flyout {
  open(): void;
  close(): void;
  toggle(): void;
  destroy(): void;
}

export function railFlyout(button: HTMLElement, title: string, id: string,
  create: (body: HTMLElement) => PanelHandle): Flyout {
  const el = (cls: string, text = '') => Object.assign(document.createElement('div'), { className: cls, textContent: text });
  const fly = el('flyout');
  const head = el('flyout-head');
  const x = Object.assign(document.createElement('button'), { className: 'flyout-close', textContent: '×', title: 'close' });
  head.append(el('flyout-title', title), x);
  const body = el('flyout-body');
  body.dataset.panel = id;   // a hook for tests, as in the dock and the tray
  fly.append(head, body);
  let handle: PanelHandle | null = null;

  // Level with its button, down to the bottom bar
  const place = () => {
    const r = button.getBoundingClientRect();
    fly.style.left = `${r.right + 6}px`;
    fly.style.top = `${Math.max(4, r.top)}px`;
  };
  let offEsc = () => {};
  // A press outside it and its button closes it. Its button toggles it itself
  const outside = (e: PointerEvent) => {
    const t = e.target as Node;
    if (!fly.contains(t) && !button.contains(t)) close();
  };
  function open() {
    if (fly.isConnected) return;
    claimRail(close);
    document.body.append(fly);
    place();
    button.classList.add('active');
    offEsc = onEscape(close, fly);
    document.addEventListener('pointerdown', outside, true);
    if (!handle) handle = create(body);
    else handle.show?.();
  }
  function close() {
    if (!fly.isConnected) return;
    fly.remove();
    releaseRail(close);
    button.classList.remove('active');
    offEsc();
    document.removeEventListener('pointerdown', outside, true);
  }
  const toggle = () => fly.isConnected ? close() : open();
  x.addEventListener('click', close);
  button.addEventListener('click', toggle);
  window.addEventListener('resize', place);
  return {
    open, close, toggle,
    destroy() { close(); handle?.destroy(); handle = null; window.removeEventListener('resize', place); },
  };
}
