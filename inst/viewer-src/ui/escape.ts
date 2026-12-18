// Escape closes the top popup, and does nothing else. Popups, flyouts and
// dialogs push their close here as they open (onEscape) and take it back as
// they close (the function it returns). One listener, on the window in the
// capture phase, so ahead of every other: with a popup open, Escape goes to
// the last one opened and stops there, so a view's tool (ui/input.js) and the
// selection bar (ui/selbar.js) keep theirs. With none open it passes through
// as before: the tool goes back to pan.
//
// The close is called, not dropped: one that declines (a dialog that may not
// close yet) keeps its place and still takes the key. Each close must take its
// entry back. An entry whose element has left the page is dropped unasked.
// Escape typed into a field outside the top popup (a name being edited in
// place) is that field's. Escape in a colour input is the browser's colour
// picker's: it closes the picker and leaves the input, and nothing else.

interface Entry { close: () => void; el?: Element | null }
const stack: Entry[] = [];

export function onEscape(close: () => void, el?: Element | null): () => void {
  const entry: Entry = { close, el };
  stack.push(entry);
  return () => {
    const i = stack.lastIndexOf(entry);
    if (i >= 0) stack.splice(i, 1);
  };
}

const editable = (t: any): boolean =>
  !!t && typeof t.matches === 'function' && (t.matches('input, textarea, select') || !!t.isContentEditable);

// The parts of a keydown it reads, so the tests can pass a plain object
type Key = Pick<KeyboardEvent, 'key' | 'target' | 'preventDefault' | 'stopImmediatePropagation'>;

// Whether `e` went to a popup; exported for the tests
export function handleEscape(e: Key): boolean {
  if (e.key !== 'Escape') return false;
  const t = e.target as any;
  if (t?.matches?.('input[type="color"]')) {
    e.preventDefault();
    e.stopImmediatePropagation();
    t.blur?.();
    return true;
  }
  while (stack.length && stack[stack.length - 1].el && !stack[stack.length - 1].el!.isConnected) stack.pop();
  const top = stack[stack.length - 1];
  if (!top) return false;
  if (editable(e.target) && !top.el?.contains(e.target as Node)) return false;
  e.preventDefault();
  e.stopImmediatePropagation();
  top.close();
  return true;
}

if (typeof window !== 'undefined') window.addEventListener('keydown', handleEscape, true);

// For the tests
export function escapeDepth(): number { return stack.length; }
