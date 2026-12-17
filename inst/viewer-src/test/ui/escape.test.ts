import { describe, it, expect, beforeEach } from 'vitest';
import { onEscape, handleEscape, escapeDepth } from '../../ui/escape.ts';

// A keydown as handleEscape reads it
const key = (k = 'Escape', target: any = null) => {
  const e = { key: k, target, prevented: false, stopped: false,
    preventDefault() { e.prevented = true; }, stopImmediatePropagation() { e.stopped = true; } };
  return e;
};
// An element: on the page or not, holding some others
const elem = (connected = true, holds: any[] = []) => ({ isConnected: connected, contains: (t: any) => holds.includes(t) });
const field = () => ({ matches: (q: string) => q === 'input, textarea, select', isContentEditable: false });

describe('Escape closes the top popup only', () => {
  const offs: (() => void)[] = [];
  beforeEach(() => { while (offs.length) offs.pop()!(); });

  it('closes the last opened, one per press, then passes through', () => {
    const closed: string[] = [];
    const a = onEscape(() => { closed.push('a'); a(); });
    const b = onEscape(() => { closed.push('b'); b(); });
    offs.push(a, b);
    expect(handleEscape(key())).toBe(true);
    expect(closed).toEqual(['b']);
    expect(handleEscape(key())).toBe(true);
    expect(closed).toEqual(['b', 'a']);
    const e = key();
    expect(handleEscape(e)).toBe(false);
    expect(e.prevented || e.stopped).toBe(false);
  });

  it('stops the key from reaching anything else', () => {
    const off = onEscape(() => off());
    offs.push(off);
    const e = key();
    handleEscape(e);
    expect(e.prevented && e.stopped).toBe(true);
  });

  it('one that declines to close keeps its place and the key', () => {
    let asked = 0;
    offs.push(onEscape(() => { asked++; }));
    expect(handleEscape(key())).toBe(true);
    expect(handleEscape(key())).toBe(true);
    expect(asked).toBe(2);
    expect(escapeDepth()).toBe(1);
  });

  it('drops a popup that has left the page', () => {
    let closed = 0;
    offs.push(onEscape(() => closed++, elem(false) as any));
    expect(handleEscape(key())).toBe(false);
    expect(closed).toBe(0);
    expect(escapeDepth()).toBe(0);
  });

  it('leaves Escape typed into a field outside the popup to that field', () => {
    const inside = field(), outside = field();
    let closed = 0;
    const off = onEscape(() => { closed++; off(); }, elem(true, [inside]) as any);
    offs.push(off);
    expect(handleEscape(key('Escape', outside))).toBe(false);
    expect(closed).toBe(0);
    expect(handleEscape(key('Escape', inside))).toBe(true);
    expect(closed).toBe(1);
  });

  it("Escape in a colour input only closes the browser's picker", () => {
    let closed = 0, blurred = 0;
    const off = onEscape(() => { closed++; off(); });
    offs.push(off);
    const swatch = { matches: (q: string) => q.includes('type="color"'), blur() { blurred++; } };
    const e = key('Escape', swatch);
    expect(handleEscape(e)).toBe(true);
    expect(e.prevented && e.stopped).toBe(true);
    expect([closed, blurred]).toEqual([0, 1]);
  });

  it('other keys are not its', () => {
    offs.push(onEscape(() => {}));
    expect(handleEscape(key('Enter'))).toBe(false);
  });
});
