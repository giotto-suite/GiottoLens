import { describe, it, expect } from 'vitest';
import { holdPage } from '../../ui/modal.ts';

// A child of <body>: its classes, as matches() reads them
const kid = (...cls: string[]) => ({
  inert: false, isConnected: true,
  matches: (q: string) => q.split(',').some(s => cls.includes(s.trim().slice(1))),
});

describe('a dialog makes the page behind it inert', () => {
  it('inerts all but the top dialog and the gate, then undoes only its own', () => {
    const app = kid('app'), gate = kid('gate'), already = kid('x');
    already.inert = true;
    const body = { children: [app, gate, already] as any[] };
    expect(holdPage(body)).toBeUndefined();
    expect(app.inert).toBe(false);

    const prefs = kid('start-overlay');
    body.children.push(prefs);
    expect(holdPage(body)).toBe(prefs);
    expect([app.inert, gate.inert, prefs.inert]).toEqual([true, false, false]);

    // A second dialog over the first: only it is live
    const modal = kid('lens-modal');
    body.children.push(modal);
    expect(holdPage(body)).toBe(modal);
    expect([app.inert, prefs.inert, modal.inert]).toEqual([true, true, false]);

    body.children.pop();
    holdPage(body);
    expect([app.inert, prefs.inert]).toEqual([true, false]);

    body.children.pop();
    holdPage(body);
    expect([app.inert, already.inert]).toEqual([false, true]);
  });
});
