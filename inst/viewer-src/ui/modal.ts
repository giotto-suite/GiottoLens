// A dialog over the page (Preferences, the project dialog, the image type
// picker) has the keyboard to itself: while one is up, the rest of the page is
// inert, so Tab stays in the dialog and nothing behind it opens, focuses or
// takes Escape. Its overlay already stops the mouse. Dialogs are found by class
// as they come and go on <body>, so none has to say so; the newest is on top.
// The viewer's gate and the bar asking for another window's code stay live.

export const DIALOGS = '.start-overlay, .lens-modal';
const KEEP = '.gate, .claim-bar';
const ours = new Set<HTMLElement>();

// Makes <body>'s children inert but the top dialog, and undoes it when none is
// left; returns the top dialog. Exported for the tests.
export function holdPage(body: { children: ArrayLike<Element> }): HTMLElement | undefined {
  const kids = Array.from(body.children) as HTMLElement[];
  let top: HTMLElement | undefined;
  for (const k of kids) if (k.matches(DIALOGS)) top = k;
  for (const k of [...ours]) {
    if (top && k !== top && k.isConnected) continue;
    k.inert = false;
    ours.delete(k);
  }
  if (top) for (const k of kids) {
    if (k === top || k.inert || k.matches(KEEP)) continue;
    k.inert = true;
    ours.add(k);
  }
  return top;
}

if (typeof document !== 'undefined' && document.body) {
  new MutationObserver(() => holdPage(document.body)).observe(document.body, { childList: true });
}
