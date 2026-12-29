// Combining objects of a project into one (adr/0047): the ticks on the
// project page's rows (ui/start.ts) and the bar over them. A project's
// objects are single datasets; those ticked are combined into a giottoMulti
// saved as an object of its own (`combine`, viewer$combine_snapshots()), and
// stay as they are. One version (snapshot) of an object at a time.
// @ts-ignore: plain JS module
import { askR } from '../core/comms.js';
import { finishedJobs, onJobs, runningJobs } from './jobs.ts';
import { drawJobSteps } from './job-steps.ts';

export interface Version {
  name: string;
  tag: string;
  object?: string | null;       // its object's uid, shared by its versions
  samples?: string[];           // a combined object's samples
}

export const isCombined = (s: Version): boolean => !!s.samples?.length;

// The object a snapshot is a version of; one saved without a uid is its own
export const objectKey = (s: Version): string => s.object || s.tag;

// The objects that can be combined, each with its versions, in `snaps`' order
// (newest first): not those combined already
export function combinable<T extends Version>(snaps: T[]): Map<string, T[]> {
  const out = new Map<string, T[]>();
  for (const s of snaps) {
    if (isCombined(s)) continue;
    const k = objectKey(s);
    if (!out.has(k)) out.set(k, []);
    out.get(k)!.push(s);
  }
  return out;
}

// The versions ticked, at most one per object
export class Picks {
  private by = new Map<string, string>();       // object -> tag
  has(s: Version): boolean { return this.by.get(objectKey(s)) === s.tag; }
  hasObject(key: string): boolean { return this.by.has(key); }
  set(s: Version, on: boolean) {
    if (on) this.by.set(objectKey(s), s.tag); else if (this.has(s)) this.by.delete(objectKey(s));
  }
  clearObject(key: string) { this.by.delete(key); }
  // Every object: its version ticked, else its newest; or none
  setAll(snaps: Version[], on: boolean) {
    for (const [key, versions] of combinable(snaps)) {
      if (!on) this.clearObject(key);
      else if (!this.hasObject(key)) this.set(versions[0], true);
    }
  }
  // Those of `snaps` ticked, in the order their objects came (by first
  // version, whichever is ticked): the samples' order
  of<T extends Version>(snaps: T[]): T[] {
    const first = (s: T) => snaps.map(objectKey).lastIndexOf(objectKey(s));
    return snaps.filter(s => !isCombined(s) && this.has(s)).sort((a, b) => first(b) - first(a));
  }
}

// Why R would not take `name` for the combined object, or null
export function nameProblem(name: string, taken: string[]): string | null {
  if (!name) return 'name the combined object';
  if (!/^[A-Za-z0-9][A-Za-z0-9._-]*$/.test(name)) return "letters, digits, '.', '_' or '-'";
  if (taken.includes(name)) return 'an object has this name';
  return null;
}

function el<K extends keyof HTMLElementTagNameMap>(tag: K, cls?: string, text?: string): HTMLElementTagNameMap[K] {
  const e = document.createElement(tag);
  if (cls) e.className = cls;
  if (text != null) e.textContent = text;
  return e;
}

// A tick box; `label` for a reader of the page
export function tick(on: boolean, label: string, change: (on: boolean) => void): HTMLInputElement {
  const t = el('input', 'start-check');
  t.type = 'checkbox';
  t.checked = on;
  t.setAttribute('aria-label', label);
  t.addEventListener('change', () => change(t.checked));
  return t;
}

// The bar: select all, the combined object's name and Combine. `snaps`: the
// snapshots listed; `redraw`: the ticks changed; `say`: the status line;
// `running`: while a combine runs, the project's page stays; `done`: the
// combined object saved.
export function combineBar(o: {
  path: string; snaps: () => Version[]; taken: string[]; picks: Picks; name: { value: string };
  redraw: () => void; say: (text: string, error?: boolean) => void;
  running: (on: boolean) => void; done: (name: string) => void;
}): HTMLElement {
  const wrap = el('div', 'start-combine');
  const bar = el('div', 'start-bulk');
  const objects = combinable(o.snaps());
  const picked = o.picks.of(o.snaps());

  const all = tick(picked.length === objects.size, 'select all', on => {
    o.picks.setAll(o.snaps(), on);
    o.redraw();
  });
  all.indeterminate = picked.length > 0 && picked.length < objects.size;
  const allLab = el('label', 'start-toggle');
  allLab.append(all, ' select all');

  const nameIn = el('input', 'start-input start-combine-name');
  nameIn.value = o.name.value;
  nameIn.spellcheck = false;
  nameIn.autocomplete = 'off';
  nameIn.setAttribute('aria-label', 'name of the combined object');
  const go = el('button', 'start-btn primary', picked.length > 1 ? `Combine ${picked.length} objects` : 'Combine');
  go.type = 'button';
  const stop = el('button', 'start-btn', 'Stop');
  stop.type = 'button';
  stop.hidden = true;
  const steps = el('div', 'imp-step-list ib-steps');
  steps.hidden = true;

  const check = () => {
    const why = picked.length < 2 ? 'select two or more objects' : nameProblem(o.name.value, o.taken);
    go.disabled = why != null;
    go.title = why ?? '';
    nameIn.hidden = picked.length < 2;
    nameIn.classList.toggle('error', picked.length > 1 && why != null);
    nameIn.title = picked.length > 1 ? why ?? '' : '';
  };
  nameIn.addEventListener('input', () => { o.name.value = nameIn.value.trim(); check(); });
  nameIn.addEventListener('keydown', ev => { if (ev.key === 'Enter' && !go.disabled) go.click(); });
  check();

  go.addEventListener('click', async () => {
    const ref = `combine-${Date.now()}`;
    const name = o.name.value;
    const job = () => [...runningJobs(), ...finishedJobs()].find(j => j.ref === ref);
    const draw = () => { const j = job(); if (j) drawJobSteps(steps, j); };
    go.hidden = true;
    stop.hidden = false;
    nameIn.disabled = all.disabled = true;
    stop.onclick = () => {
      const j = runningJobs().find(x => x.ref === ref);
      if (j) askR('cancel_job', { id: j.id }).catch(() => {});
    };
    o.running(true);
    o.say(`combining ${picked.length} objects into ${name}`);
    const off = onJobs(draw);
    const ticker = setInterval(draw, 1000);
    try {
      await askR('combine', { project: o.path, snapshots: picked.map(s => s.name), name, ref });
      o.running(false);
      o.say(`combined ${picked.length} objects into ${name}`);
      o.done(name);
    } catch (e: any) {
      o.running(false);
      o.say(e.code === 'cancelled' ? 'combine stopped' : `not combined: ${e.message}`, e.code !== 'cancelled');
      go.hidden = false;
      stop.hidden = true;
      nameIn.disabled = all.disabled = false;
    } finally {
      clearInterval(ticker);
      off();
    }
  });

  bar.append(allLab, el('span', 'ib-grow'), nameIn, stop, go);
  wrap.append(bar, steps);
  return wrap;
}
