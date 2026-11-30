// The new project form's state (ui/create.ts, adr/0035). No DOM here.

// `s` in letters, digits, '.', '_' and '-': other characters become '_', as
// R's .import_clean_name()
export const cleanName = (s: string): string =>
  s.trim().replace(/[^A-Za-z0-9._-]+/g, '_').replace(/^[._-]+|[._-]+$/g, '');

// A project name R takes (.import_name_check())
export const validName = (s: string): boolean => /^[A-Za-z0-9][A-Za-z0-9._-]*$/.test(s);

// `name` in folder `parent`, with the separator `parent` uses
export function joinPath(parent: string, name: string): string {
  if (!parent) return name;
  const sep = parent.includes('\\') && !parent.includes('/') ? '\\' : '/';
  return parent.replace(/[\\/]+$/, '') + sep + name;
}

// A field R fills until the user edits it
export interface Auto { value: string; edited: boolean }

export const auto = (value = ''): Auto => ({ value, edited: false });

// `a` with R's `value`, unless the user edited it
export function fill(a: Auto, value: string | null | undefined): Auto {
  return a.edited ? a : auto(value ?? '');
}

// `a` as the user typed it
export const edit = (value: string): Auto => ({ value, edited: true });

// The run's details R read (`import_name` `details`) as label and value:
// keys in words, times in the page's locale
export function detailRows(details: Record<string, string> | null | undefined): [string, string][] {
  if (!details || Array.isArray(details)) return [];
  return Object.entries(details).map(([k, v]) => {
    const label = k.replace(/_/g, ' ').replace(/^./, c => c.toUpperCase())
      .replace(/\bid\b/i, 'ID').replace(/\bsn\b/i, 'SN');
    const t = /_time$/.test(k) ? new Date(v) : null;
    const value = t && !isNaN(t.getTime()) ? t.toLocaleString(undefined,
      { year: 'numeric', month: 'short', day: 'numeric', hour: '2-digit', minute: '2-digit' }) : v;
    return [label, value];
  });
}

export interface CreateState { platform: string; dir: string; name: string; parent: string }

// Why the project cannot be created yet, else null
export function blocked(s: CreateState): string | null {
  if (!s.platform) return 'choose a technology';
  if (!s.dir) return 'choose the dataset folder';
  if (!s.name) return 'give the project a name';
  if (!validName(s.name)) return "the project name must be letters, digits, '.', '_' or '-'";
  if (!s.parent) return 'choose the folder the project goes in';
  return null;
}
