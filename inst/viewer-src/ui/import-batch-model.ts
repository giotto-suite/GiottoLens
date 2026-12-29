// The import form for several datasets at once (ui/import-batch.ts): a list
// of datasets, each detected by R on its own (`import_detect`) and imported
// as its own snapshot of the project, one after another. Datasets come one
// folder at a time, or from a folder R scans for them (`import_scan`).
// No DOM here.
import { PATH_COLUMNS, togglable, type FieldValue, type ImportForm, type PathInfo, type Row } from './import-model.ts';
import { validName } from './create-model.ts';

// Where a dataset is: being detected, ready to import (or not, `problem()`),
// R could not read it, and once Import runs, its place in the queue
export type EntryState = 'detecting' | 'ready' | 'error' | 'queued' | 'importing' | 'done' | 'failed' | 'cancelled';

export interface Entry {
  id: number;
  dir: string;
  platform: string;
  state: EntryState;
  form?: ImportForm;
  values?: Record<string, FieldValue>;   // the form's values as edited (drawImportForm's)
  name: string;                          // the snapshot's name
  nameEdited: boolean;
  description: string;
  error?: string;                        // R's answer when it could not read the folder, or the import failed
  path?: string;                         // the snapshot imported
}

// A folder R found in a scan: its technology and, if R read one, its name
export interface ScanHit { dir: string; platform: string; name?: string }
export interface ScanResult { dir: string; datasets: ScanHit[] }

let nextId = 1;
export function newEntry(dir: string, platform: string, name = ''): Entry {
  return { id: nextId++, dir, platform, state: 'detecting', name, nameEdited: false, description: '' };
}

// Paths compared as R would see them: no trailing separator
const norm = (p: string) => p.replace(/[\\/]+$/, '');
export const sameDir = (a: string, b: string): boolean => norm(a) === norm(b);

// The snapshot name a dataset starts with: the sample's name R read, else
// the folder's, made one R takes
export function defaultName(form: ImportForm | undefined, dir: string): string {
  const raw = form?.name || norm(dir).split(/[\\/]/).pop() || 'dataset';
  return raw.trim().replace(/[^A-Za-z0-9._-]+/g, '_').replace(/^[._-]+|[._-]+$/g, '') || 'dataset';
}

// `base`, or `base_2`, `base_3`, ... the first not in `taken`
export function uniqueName(base: string, taken: Iterable<string>): string {
  const t = new Set(taken);
  if (!t.has(base)) return base;
  let i = 2;
  while (t.has(`${base}_${i}`)) i++;
  return `${base}_${i}`;
}

// Names given to more than one dataset of the list
export function duplicateNames(entries: Entry[]): Set<string> {
  const seen = new Set<string>();
  const dup = new Set<string>();
  for (const e of entries) {
    if (e.state === 'error') continue;
    if (seen.has(e.name)) dup.add(e.name);
    seen.add(e.name);
  }
  return dup;
}

// A load switch per path field: the file is needed while it is on
const LOADS: Record<string, string> = {
  transcript_path: 'load_transcripts', expression_path: 'load_expression',
  cell_metadata_path: 'load_cellmeta', metadata_path: 'load_cellmeta',
};

// The files the import reads, as R found them: how many are there and the
// labels of those needed and missing. Rows switched off are left out.
export interface FileCheck { found: number; missing: string[] }

export function fileCheck(form: ImportForm, values: Record<string, FieldValue> = {}): FileCheck {
  const out: FileCheck = { found: 0, missing: [] };
  const val = (k: string) => (k in values ? values[k] : form.fields.find(f => f.key === k)?.value);
  const note = (info: PathInfo | undefined, path: string, needed: boolean, label: string) => {
    if (!path && !needed) return;
    if (info?.exists) out.found++;
    else if (needed || path) out.missing.push(label);
  };
  for (const f of form.fields) {
    if (f.type === 'path') {
      // Its load switch off: not read, so not counted
      if (LOADS[f.key] && val(LOADS[f.key]) !== true) continue;
      const needed = !!LOADS[f.key];
      const path = String(val(f.key) ?? '');
      // A path edited here has no info until R detects again: trusted
      const info = path === String(f.value ?? '') ? f.info : { path, exists: true, dir: false, size: null };
      note(info, path, needed, f.label);
    } else if (f.type === 'rows') {
      const rows = (val(f.key) ?? []) as Row[];
      for (const r of rows) {
        if (togglable(f) && r.on === false) continue;
        for (const c of f.columns ?? []) {
          if (!PATH_COLUMNS.has(c)) continue;
          const path = String(r[c] ?? '');
          const info = r[c + '_info'] as PathInfo | undefined;
          note(info ?? (path ? { path, exists: true, dir: false, size: null } : undefined), path,
            c === 'path', `${f.label}: ${String(r.name ?? r.feat_type ?? c)}`);
        }
      }
    }
  }
  return out;
}

// The dataset's images (the images group's rows): those loaded of all found
export function imageCount(form: ImportForm, values: Record<string, FieldValue> = {}): { on: number; total: number } {
  let on = 0;
  let total = 0;
  for (const f of form.fields) {
    if (f.group !== 'images' || f.type !== 'rows') continue;
    for (const r of ((values[f.key] ?? f.value ?? []) as Row[])) {
      total++;
      if (r.on !== false) on++;
    }
  }
  return { on, total };
}

// Why a dataset cannot be imported as it is, else null
export function problem(e: Entry, dups: Set<string>): string | null {
  if (e.state === 'detecting') return 'detecting';
  if (e.state === 'error') return e.error ?? 'R could not read the folder';
  if (!e.form) return 'not detected';
  if (e.form.problem) return e.form.problem;
  if (!e.name) return 'give the snapshot a name';
  if (!validName(e.name)) return "the snapshot name must be letters, digits, '.', '_' or '-'";
  if (dups.has(e.name)) return `another dataset is also named ${e.name}`;
  const files = fileCheck(e.form, e.values);
  if (files.missing.length) return `missing: ${files.missing.join(', ')}`;
  return null;
}

// The list at a glance: how many datasets, how many ready, how many need
// attention (they cannot import), how many R is still reading
export interface Overview { total: number; ready: number; attention: number; detecting: number; done: number }

export function overview(entries: Entry[]): Overview {
  const dups = duplicateNames(entries);
  const o: Overview = { total: entries.length, ready: 0, attention: 0, detecting: 0, done: 0 };
  for (const e of entries) {
    if (e.state === 'done') o.done++;
    else if (e.state === 'detecting') o.detecting++;
    else if (e.state === 'failed' || problem(e, dups)) o.attention++;
    else o.ready++;
  }
  return o;
}

export function overviewText(o: Overview): string {
  if (!o.total) return 'no datasets yet';
  const parts = [`${o.total} dataset${o.total === 1 ? '' : 's'}`];
  if (o.done) parts.push(`${o.done} imported`);
  if (o.ready) parts.push(`${o.ready} ready`);
  if (o.attention) parts.push(`${o.attention} need${o.attention === 1 ? 's' : ''} attention`);
  if (o.detecting) parts.push(`${o.detecting} detecting`);
  return parts.join(' · ');
}

// The datasets Import runs: those not imported yet. Null and why when it
// cannot run.
export function toImport(entries: Entry[]): { entries: Entry[]; blocked: string | null } {
  const left = entries.filter(e => e.state !== 'done');
  if (!left.length) return { entries: [], blocked: entries.length ? 'every dataset is imported' : 'add a dataset' };
  const dups = duplicateNames(entries);
  const bad = left.filter(e => problem(e, dups));
  if (bad.length) {
    const n = bad.length;
    return { entries: left, blocked: `${n} dataset${n === 1 ? '' : 's'} need${n === 1 ? 's' : ''} attention` };
  }
  return { entries: left, blocked: null };
}

// What the dataset holds and the import reads, in brief, for its bar: its
// size as R read it and its images, each thing loaded (switched on), then
// its panel
export function contents(form: ImportForm, values: Record<string, FieldValue> = {}): string[] {
  const out: string[] = [];
  const info = (re: RegExp) => form.info.find(i => re.test(i.label))?.value;
  const cells = info(/^cells$/i);
  if (cells) out.push(`${cells} cells`);
  const fovs = info(/^fovs$/i);
  if (fovs) out.push(`${fovs} FOV${fovs === '1' ? '' : 's'}`);
  const im = imageCount(form, values);
  if (im.total) out.push(im.on === im.total ? `${im.total} image${im.total === 1 ? '' : 's'}` : `${im.on} of ${im.total} images`);
  const val = (k: string) => (k in values ? values[k] : form.fields.find(f => f.key === k)?.value);
  for (const f of form.fields) {
    if (f.type === 'bool' && /^load_/.test(f.key) && val(f.key) === true) {
      out.push(f.label.replace(/^load\s+/i, '').toLowerCase());
    }
  }
  const bounds = form.fields.find(f => f.key === 'bounds_path' && f.type === 'rows');
  if (bounds) {
    const on = ((val(bounds.key) ?? []) as Row[]).filter(r => r.on !== false).map(r => String(r.name ?? ''));
    if (on.length) out.push(`boundaries (${on.join(', ')})`);
  }
  // Last: the longest, cut short on a narrow bar
  const panel = info(/^panel$/i);
  if (panel) out.push(`panel ${panel}`);
  return out;
}
