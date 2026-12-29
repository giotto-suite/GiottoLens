// A project's objects as its page shows them (ui/start.ts): a row each, that
// expands to what the dataset is, its versions and saves (adr/0048).
// Pure but for the elements it makes; the page does the asking.
import { isCombined, objectKey, type Version } from './combine.ts';

export interface ObjectVersion extends Version {
  parents: string[];
  cells?: number | null;
  features?: number | null;
  dataset?: Record<string, string> | null;    // what the import read of the run
}

// An object: its versions, newest first; `name`: its first version's
export interface ProjectObject<T> { key: string; name: string; combined: boolean; versions: T[] }

// The objects of `snaps` (newest first), in the order they were made, so a
// row stays in its place when an object gets a new version
export function projectObjects<T extends ObjectVersion>(snaps: T[]): ProjectObject<T>[] {
  const by = new Map<string, T[]>();
  for (const s of snaps) {
    const k = objectKey(s);
    if (!by.has(k)) by.set(k, []);
    by.get(k)!.push(s);
  }
  const first = (v: T[]) => snaps.indexOf(v[v.length - 1]);
  return [...by].map(([key, versions]) => ({
    key, versions, name: versions[versions.length - 1].name, combined: versions.some(isCombined),
  })).sort((a, b) => first(b.versions) - first(a.versions));
}

// The combined objects made from any version of `o`
export function combinedFrom<T extends ObjectVersion>(o: ProjectObject<T>, all: ProjectObject<T>[]): ProjectObject<T>[] {
  const own = new Set(o.versions.map(v => v.tag));
  return all.filter(c => c !== o && c.combined && c.versions.some(v => v.parents.some(p => own.has(p))));
}

export interface ObjectSave { snapshot: string | null; updated: string | null }

const newestFirst = (a: ObjectSave, b: ObjectSave) => (Date.parse(b.updated ?? '') || 0) - (Date.parse(a.updated ?? '') || 0);

// `saves` by the key of the object they are on, newest first; under '' those
// whose snapshot is gone. `snaps`: every snapshot, listed or not.
export function savesByObject<S extends ObjectSave>(snaps: Version[], saves: S[]): Map<string, S[]> {
  const key = new Map(snaps.map(s => [s.name, objectKey(s)]));
  const by = new Map<string, S[]>();
  for (const s of [...saves].sort(newestFirst)) {
    const k = (s.snapshot != null && key.get(s.snapshot)) || '';
    if (!by.has(k)) by.set(k, []);
    by.get(k)!.push(s);
  }
  return by;
}

// When an object last got a version or a save (ms; 0 when not recorded)
export function lastWorked(o: ProjectObject<ObjectVersion & { created: string | null }>, saves: ObjectSave[] = []): number {
  return Math.max(...o.versions.map(v => Date.parse(v.created ?? '') || 0), ...saves.map(s => Date.parse(s.updated ?? '') || 0));
}

// What opens an object as it was last left: its newest save, `saves` being
// newest first, or work a viewer of one's own left, unless a version was made
// since; then that version (null)
export function latestSave<S extends ObjectSave & { mine?: boolean }>(newest: { created: string | null }, saves: S[]): S | null {
  const s = saves.find(x => x.snapshot != null && x.mine !== false);
  return s && (Date.parse(s.updated ?? '') || 0) >= (Date.parse(newest.created ?? '') || 0) ? s : null;
}

// The objects of `objs` worked on, the one worked on last first: combined
// ones, and datasets with more than the version they were made as, or with
// saves. `all`: the objects with every version, listed or not.
export function workedOn<T extends ObjectVersion & { created: string | null }>(objs: ProjectObject<T>[],
  all: ProjectObject<T>[], saves: Map<string, ObjectSave[]>): ProjectObject<T>[] {
  const whole = new Map(all.map(o => [o.key, o]));
  const last = (o: ProjectObject<T>) => lastWorked(whole.get(o.key) ?? o, saves.get(o.key));
  return objs.filter(o => o.combined || (whole.get(o.key) ?? o).versions.length > 1 || saves.has(o.key))
    .sort((a, b) => last(b) - last(a));
}

// The thumbnail of a snapshot: its own, else that of the newest version of
// its object that has one
export function thumbOf(s: Version, snaps: Version[], thumbs: Record<string, string>): string | null {
  if (thumbs[s.tag]) return thumbs[s.tag];
  const v = snaps.find(o => objectKey(o) === objectKey(s) && thumbs[o.tag]);
  return v ? thumbs[v.tag] : null;
}

// The import's fields shown, in order (R's .dataset_facts(); the rest are not)
const FACTS: [string, string][] = [
  ['platform', 'Technology'], ['region_name', 'Region'], ['run_name', 'Run'], ['run_start_time', 'Run started'],
  ['slide_id', 'Slide'], ['cassette_name', 'Cassette'], ['panel_name', 'Panel'],
  ['preservation_method', 'Preservation'], ['instrument_sn', 'Instrument'],
];

// What an overview says of an object that its row does not (its cells; its
// technology too, where the row has that column): features as its newest
// version has them, and its dataset as the version that recorded it has it
export function objectFacts(o: ProjectObject<ObjectVersion>, technology: boolean, day: (iso: string) => string = x => x): [string, string][] {
  const out: [string, string][] = [];
  const now = o.versions[0];
  if (now.features != null) out.push(['Features', now.features.toLocaleString('en-US')]);
  const d = o.versions.find(v => v.dataset)?.dataset ?? {};
  for (const [k, label] of FACTS) {
    if (d[k] && (technology || k !== 'platform')) out.push([label, k === 'run_start_time' ? day(d[k]) : d[k]]);
  }
  return out;
}

// A combined object's samples, each with the version it was made from when
// that is in the project under the sample's name (its own or its object's)
export function samplesOf<T extends ObjectVersion>(o: ProjectObject<T>, all: ProjectObject<T>[]):
  { name: string; from: ProjectObject<T> | null; version: T | null }[] {
  const names = o.versions.find(isCombined)?.samples ?? [];
  const parents = new Set(o.versions.flatMap(v => v.parents));
  const made = all.filter(x => x !== o).flatMap(x => x.versions.filter(v => parents.has(v.tag)).map(v => ({ x, v })));
  return names.map(name => {
    const m = made.find(({ v }) => v.name === name) ?? made.find(({ x }) => x.name === name);
    return { name, from: m?.x ?? null, version: m?.v ?? null };
  });
}

// A thumbnail's box, the same size with or without its picture. `go`: what a
// press does; without it, only a picture.
export function thumbBox(url: string | null, tag: string, name: string, go: (() => void) | null = null): HTMLElement {
  const box = document.createElement(go ? 'button' : 'div');
  box.className = 'start-thumb';
  box.dataset.thumb = tag;
  if (go) {
    (box as HTMLButtonElement).type = 'button';
    box.setAttribute('aria-label', name);
    box.addEventListener('click', go);
  }
  setThumb(box, url);
  return box;
}

export function setThumb(box: HTMLElement, url: string | null) {
  if (!url) { box.replaceChildren(); return; }
  const img = document.createElement('img');
  img.src = url;
  img.alt = '';
  box.replaceChildren(img);
}

export function factList(facts: [string, string][]): HTMLElement {
  const dl = document.createElement('dl');
  dl.className = 'start-facts';
  for (const [k, v] of facts) {
    const dt = document.createElement('dt');
    dt.textContent = k;
    const dd = document.createElement('dd');
    dd.textContent = v;
    dl.append(dt, dd);
  }
  return dl;
}
