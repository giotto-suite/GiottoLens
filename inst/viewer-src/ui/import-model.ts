// The import form's data (adr/0035): R detects a dataset folder and answers
// the form (`import_detect`); the page edits the values and sends them back
// (`import_code`, `import_run`). Paths are picked in dialogs R opens
// (`browse`); the page only shows them. No DOM here; ui/import.ts draws the form.

export interface PathInfo { path: string; exists: boolean; dir: boolean; size: number | null }

export type Row = Record<string, string | boolean | PathInfo | undefined> & { on?: boolean };

export type FieldValue = string | number | boolean | Row[] | null;

// The dialogs R opens for a path (`browse` purposes)
export type Pick = 'file' | 'folder';

export interface Field {
  key: string;
  label: string;
  group: 'files' | 'images' | 'loading';
  type: 'path' | 'rows' | 'bool' | 'number' | 'text' | 'choice';
  value: FieldValue;
  default: FieldValue;
  help?: string | null;
  info?: PathInfo;              // a path field's file
  pick?: Pick[];                // a path field's dialogs
  columns?: string[];           // a rows field's text columns
  min?: number;
  optional?: boolean;           // a number field that can be empty (null)
  choices?: Choice[];           // a choice field's values, as buttons in a row
  redetect?: boolean;           // a choice field whose value R detects the form with
}

export interface Choice { value: string | number; label: string }

export interface ImportForm {
  platform: string;
  label: string;
  dir: string;
  options?: Record<string, FieldValue>;  // the redetect values the form was detected with
  name?: string;                // the sample's name from the run's files (adr/0036)
  name_source?: string;
  description?: string | null;
  info: { label: string; value: string }[];
  notes: string[];
  fields: Field[];
  project: string;
  snapshot: string;
  code: string;
  problem?: string;
}

export const GROUPS: { id: Field['group']; title: string }[] = [
  { id: 'files', title: 'Files' },
  { id: 'images', title: 'Images' },
  { id: 'loading', title: 'Loading' },
];

// Columns holding paths, whose rows get a file status and a file dialog
export const PATH_COLUMNS = new Set(['path', 'alignment']);

// Rows a field's rows can be switched off in (the others have no `on`)
export const togglable = (f: Field): boolean => f.key !== 'feat_type';

const strip = (r: Row): Row => {
  const out: Row = {};
  for (const [k, v] of Object.entries(r)) if (!k.endsWith('_info')) out[k] = v;
  return out;
};

// A value without what R added for display (path info), as R takes it
export function clean(v: FieldValue): FieldValue {
  return Array.isArray(v) ? v.map(strip) : v;
}

// The values to edit, from the form: a copy, so the form keeps R's
export function initialValues(form: ImportForm): Record<string, FieldValue> {
  const out: Record<string, FieldValue> = {};
  for (const f of form.fields) out[f.key] = Array.isArray(f.value) ? f.value.map(r => ({ ...r })) : f.value;
  return out;
}

const canon = (f: Field, v: FieldValue): string => {
  if (!Array.isArray(v)) return JSON.stringify(v);
  const rows = (v as Row[]).map(strip).filter(r => !togglable(f) || r.on !== false)
    .map(r => (f.columns ?? []).map(c => String(r[c] ?? '').trim()));
  return JSON.stringify(rows);
};

// Whether a field's value differs from the reader's default: R passes the
// reader only those
export function changed(f: Field, v: FieldValue): boolean {
  if (f.type === 'number') {
    const num = (x: FieldValue) => (x == null ? null : Number(x));
    return num(v) !== num(f.default);
  }
  return canon(f, v) !== canon(f, f.default);
}

// A new project: folder `name` in folder `parent` (adr/0036)
export interface NewProject { parent: string; name: string }

// What import_code / import_run send: `project`, the project imported into,
// or a new one (`new_project`). `analyze`: start Preprocessing when the
// imported snapshot opens
export function request(form: ImportForm, values: Record<string, FieldValue>,
  project: string | NewProject, snapshot: string, description: string, analyze = false) {
  const vals: Record<string, FieldValue> = {};
  for (const f of form.fields) vals[f.key] = clean(values[f.key] ?? f.value);
  const where = typeof project === 'string' ? { project } : { project: '', new_project: project };
  return { platform: form.platform, dir: form.dir, options: form.options ?? {}, values: vals, ...where,
    snapshot, description, analyze };
}

// An empty row for a rows field
export function blankRow(f: Field): Row {
  const r: Row = {};
  for (const c of f.columns ?? []) r[c] = '';
  if (togglable(f)) r.on = true;
  return r;
}

export function formatSize(n: number | null | undefined): string {
  if (n == null || !isFinite(n)) return '';
  const u = ['B', 'KB', 'MB', 'GB', 'TB'];
  let i = 0;
  while (n >= 1024 && i < u.length - 1) { n /= 1024; i++; }
  return `${n < 10 && i ? n.toFixed(1) : Math.round(n)} ${u[i]}`;
}

// A path's status as the form shows it
export function pathStatus(info: PathInfo | undefined, needed: boolean): { text: string; cls: string } {
  if (!info || !info.path) return needed ? { text: 'none', cls: 'missing' } : { text: '', cls: '' };
  if (!info.exists) return { text: 'not found', cls: 'missing' };
  return { text: '\u2713 ' + (info.dir ? 'folder' : formatSize(info.size)), cls: 'ok' };
}

// A checklist row for an import's step: its mark, the time it took or has
// run (`nowMs`: R's clock, ms), and how far it is where it counts its work
export interface StepRow { label: string; state: string; mark: string; time: string; pct: number | null; count: string }

export function stepRows(steps: { label: string; state: string; started?: number; ended?: number;
  done?: number; total?: number }[], nowMs: number): StepRow[] {
  const MARK: Record<string, string> = { pending: '\u25cb', running: '\u25d4', done: '\u2713', error: '\u2717' };
  return steps.map(s => {
    const end = s.state === 'running' ? nowMs : s.ended != null ? s.ended * 1000 : null;
    const time = s.started != null && end != null ? duration(end - s.started * 1000) : '';
    const counted = s.state === 'running' && s.total != null && s.total > 0 && s.done != null;
    return {
      label: s.label, state: s.state, mark: MARK[s.state] ?? '', time,
      pct: counted ? Math.min(100, Math.round(100 * s.done! / s.total!)) : null,
      count: counted ? `${s.done}/${s.total}` : '',
    };
  });
}

// "4s", "2m 05s", "1h 02m"
export function duration(ms: number): string {
  const s = Math.max(0, Math.round(ms / 1000));
  if (s < 60) return `${s}s`;
  const m = Math.floor(s / 60);
  if (m < 60) return `${m}m ${String(s % 60).padStart(2, '0')}s`;
  return `${Math.floor(m / 60)}h ${String(m % 60).padStart(2, '0')}m`;
}
