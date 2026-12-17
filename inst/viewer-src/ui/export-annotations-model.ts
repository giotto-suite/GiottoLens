// The annotations' export window (ui/export-annotations.ts), its pure part:
// the choices and what is sent to R, which maps and writes the file
// (R/annotations.R .annotation_export(), adr/0043).

// The formats R writes, by extension (R's .export_formats)
export const EXPORT_FORMATS: { ext: string; label: string }[] = [
  { ext: 'geojson', label: 'GeoJSON (QuPath)' },
  { ext: 'gpkg', label: 'GeoPackage' },
  { ext: 'shp', label: 'Shapefile' },
  { ext: 'kml', label: 'KML' },
  { ext: 'gml', label: 'GML' },
  { ext: 'wkt', label: 'WKT (one shape a line, no names)' },
];

export interface ExportChoices { which: 'all' | 'selected'; coords: string; format: string }

// The names written: all, or the selected one (none selected: all)
export function exportNames(annotations: { id: string; name: string }[], which: ExportChoices['which'],
                            selectedId: string | null): string[] {
  if (which === 'selected') {
    const a = annotations.find(x => x.id === selectedId);
    if (a) return [a.name];
  }
  return annotations.map(a => a.name);
}

// The save button's label: "Save 3…", or "Replace" once R found the file there
export function saveLabel(n: number, exists: boolean): string {
  return exists ? 'Replace' : `Save ${n}…`;
}

// What the window says when the file is written
export function savedNote(n: number, path: string): string {
  return `Saved ${n} annotation${n === 1 ? '' : 's'} to ${path}`;
}
