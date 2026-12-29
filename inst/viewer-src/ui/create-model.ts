// The new project form's state (ui/create.ts, adr/0036). No DOM here.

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

// Why a new project of `name` in folder `parent` cannot be made, else null
export function projectBlocked(name: string, parent: string): string | null {
  if (!name) return 'give the project a name';
  if (!validName(name)) return "the project name must be letters, digits, '.', '_' or '-'";
  if (!parent) return 'choose the folder the project goes in';
  return null;
}
