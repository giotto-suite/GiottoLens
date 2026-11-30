// The technologies the new project form offers (ui/create.ts, adr/0035):
// `id` the platform R imports (R/import.R .import_platforms()), `importable`
// whether it can be imported (a button shown disabled when not), and an icon
// drawn for each instrument or slide. Icons are SVG on a 48 by 48 grid, in currentColor with dark windows
// and screens.

export interface Platform { id: string; label: string; importable: boolean; icon: string }

const svg = (body: string) =>
  `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 48 48" fill="none" aria-hidden="true">${body}</svg>`;

const LINE = 'stroke="currentColor" stroke-linejoin="round" stroke-linecap="round"';

// A slide with a label at its left end
const SLIDE = `<rect x="2" y="14" width="44" height="20" rx="1.5" ${LINE} stroke-width="1.75"/>`
  + '<rect x="2" y="14" width="8" height="20" rx="1.5" fill="currentColor" fill-opacity="0.22"/>'
  + `<line x1="10" y1="14" x2="10" y2="34" ${LINE} stroke-width="1.75"/>`;

// Visium: four capture areas of offset rows of spots
function visium(): string {
  let out = SLIDE;
  for (const x0 of [12, 20.5, 29, 37.5]) {
    out += `<rect x="${x0}" y="20.5" width="7" height="7" rx="0.6" ${LINE} stroke-width="1"/>`;
    for (let r = 0; r < 3; r++) {
      for (let c = 0; c < 3; c++) {
        const cx = x0 + 1.5 + c * 2 + (r % 2 ? 0.6 : 0);
        out += `<circle cx="${cx.toFixed(2)}" cy="${(22.1 + r * 1.9).toFixed(2)}" r="0.55" fill="currentColor"/>`;
      }
    }
  }
  return out;
}

// Visium HD: two capture areas of a fine square grid
function visiumHD(): string {
  let out = SLIDE;
  const y0 = 18.5, w = 11, k = 1.375;
  for (const x0 of [14, 30]) {
    out += `<rect x="${x0}" y="${y0}" width="${w}" height="${w}" rx="0.6" fill="currentColor" fill-opacity="0.12"/>`;
    for (let i = 1; i < 8; i++) {
      const a = (x0 + i * k).toFixed(3), b = (y0 + i * k).toFixed(3);
      out += `<line x1="${a}" y1="${y0}" x2="${a}" y2="${y0 + w}" stroke="currentColor" stroke-width="0.45"/>`
        + `<line x1="${x0}" y1="${b}" x2="${x0 + w}" y2="${b}" stroke="currentColor" stroke-width="0.45"/>`;
    }
    out += `<rect x="${x0}" y="${y0}" width="${w}" height="${w}" rx="0.6" ${LINE} stroke-width="1.2"/>`;
  }
  return out;
}

// Stereo-seq: a square chip with track lines, a 13 by 13 field of spots and
// a corner mark
function stereoseq(): string {
  let out = `<rect x="6" y="6" width="36" height="36" rx="2" ${LINE} stroke-width="1.75"/>`
    + '<rect x="9" y="9" width="30" height="30" fill="currentColor" fill-opacity="0.1"/>';
  for (const p of [19, 29]) {
    out += `<line x1="${p}" y1="9" x2="${p}" y2="39" stroke="currentColor" stroke-width="0.6" stroke-opacity="0.6"/>`
      + `<line x1="9" y1="${p}" x2="39" y2="${p}" stroke="currentColor" stroke-width="0.6" stroke-opacity="0.6"/>`;
  }
  for (let r = 0; r < 13; r++) {
    for (let c = 0; c < 13; c++) {
      out += `<circle cx="${(11.2 + c * 2.13).toFixed(2)}" cy="${(11.2 + r * 2.13).toFixed(2)}" r="0.5" fill="currentColor" fill-opacity="0.9"/>`;
    }
  }
  return out + '<path d="M6 12V8a2 2 0 0 1 2-2h4z" fill="currentColor"/>';
}

const XENIUM =
    '<rect x="4" y="38.6" width="3" height="1.6" rx="0.4" fill="#0b0f14"/>'
    + '<rect x="41" y="38.6" width="3" height="1.6" rx="0.4" fill="#0b0f14"/>'
    + '<rect x="1" y="12.5" width="46" height="26.5" rx="2.5" fill="currentColor" fill-opacity="0.12" stroke="currentColor" stroke-width="1.1" stroke-linejoin="round"/>'
    + '<rect x="2.2" y="13.7" width="27.6" height="23.6" rx="2.2" fill="none" stroke="currentColor" stroke-width="1.1" stroke-linejoin="round" stroke-opacity="0.5"/>'
    + '<rect x="3" y="14.5" width="26" height="21.5" rx="1.8" fill="#0b0f14" stroke="currentColor" stroke-width="0.9"/>'
    + '<rect x="4.5" y="15.6" width="23" height="0.6" rx="0.3" fill="#fff" fill-opacity="0.35"/>'
    + '<rect x="4.5" y="20.2" width="23" height="0.5" rx="0.25" fill="#fff" fill-opacity="0.25"/>'
    + '<rect x="13" y="34.4" width="6" height="1.8" rx="0.5" fill="#60a5fa"/>'
    + '<rect x="30.5" y="14.3" width="15" height="9.5" rx="0.8" fill="currentColor" fill-opacity="0.12" stroke="currentColor" stroke-width="1.1" stroke-linejoin="round"/>'
    + '<rect x="31.2" y="15" width="13.6" height="8.1" rx="0.5" fill="#05070a"/>'
    + '<ellipse cx="39.08" cy="19.05" rx="1.76" ry="2.27" fill="#ec4899" fill-opacity="0.75"/>'
    + '<ellipse cx="41.46" cy="18.64" rx="1.32" ry="1.78" fill="#22d3ee" fill-opacity="0.7"/>'
    + '<circle cx="40.22" cy="20.02" r="0.97" fill="#a78bfa" fill-opacity="0.8"/>'
    + '<rect x="30.5" y="33.6" width="15.5" height="4" rx="0.6" fill="none" stroke="currentColor" stroke-width="1.1" stroke-linejoin="round"/>'
    + '<rect x="35.5" y="36.2" width="5" height="1.2" rx="0.4" fill="#60a5fa"/>';
const ATERA =
    '<rect x="9" y="3" width="15" height="40" fill="currentColor" fill-opacity="0.12" stroke="currentColor" stroke-width="1.1" stroke-linejoin="round"/>'
    + '<rect x="10.3" y="4.5" width="12.4" height="10.5" fill="currentColor" fill-opacity="0.24" stroke="currentColor" stroke-width="1.1" stroke-linejoin="round"/>'
    + '<rect x="12.6" y="6.5" width="7.8" height="5.6" fill="currentColor" fill-opacity="0.45" stroke="currentColor" stroke-width="1.1" stroke-linejoin="round" stroke-opacity="0.6"/>'
    + '<path d="M10.3 4.5L12.6 6.5M22.7 4.5L20.4 6.5M10.3 15L12.6 12.1M22.7 15L20.4 12.1" stroke="currentColor" stroke-width="1.1" stroke-linejoin="round" stroke-opacity="0.6"/>'
    + '<rect x="11.8" y="12.3" width="9.4" height="1.3" rx="0.3" fill="currentColor" fill-opacity="0.65"/>'
    + '<line x1="9" y1="17.5" x2="24" y2="17.5" stroke="currentColor" stroke-width="1.1" stroke-linejoin="round"/>'
    + '<line x1="9" y1="21.5" x2="24" y2="21.5" stroke="currentColor" stroke-width="1.1" stroke-linejoin="round"/>'
    + '<line x1="10.3" y1="22.6" x2="22.7" y2="22.6" stroke="#60a5fa" stroke-width="0.8"/>'
    + '<rect x="10.3" y="23.2" width="12.4" height="13.8" fill="currentColor" fill-opacity="0.24" stroke="currentColor" stroke-width="1.1" stroke-linejoin="round"/>'
    + '<line x1="14.43" y1="23.2" x2="14.43" y2="37" stroke="currentColor" stroke-width="1.1" stroke-linejoin="round"/>'
    + '<line x1="18.57" y1="23.2" x2="18.57" y2="37" stroke="currentColor" stroke-width="1.1" stroke-linejoin="round"/>'
    + '<line x1="9" y1="39" x2="24" y2="39" stroke="currentColor" stroke-width="1.1" stroke-linejoin="round"/>'
    + '<rect x="24" y="2.5" width="16" height="40" rx="0.6" fill="#0b0f14" stroke="currentColor" stroke-width="0.9"/>'
    + '<rect x="25" y="3.5" width="14" height="9" rx="0.4" fill="#05070a"/>'
    + '<ellipse cx="29.90" cy="8.00" rx="2.80" ry="2.52" fill="#22d3ee" fill-opacity="0.75"/>'
    + '<ellipse cx="33.68" cy="7.55" rx="2.10" ry="1.98" fill="#facc15" fill-opacity="0.7"/>'
    + '<circle cx="31.72" cy="9.08" r="1.08" fill="#60a5fa" fill-opacity="0.8"/>'
    + '<line x1="24.5" y1="18.5" x2="39.5" y2="18.5" stroke="currentColor" stroke-opacity="0.35" stroke-width="0.6"/>'
    + '<line x1="24.5" y1="23.5" x2="39.5" y2="23.5" stroke="currentColor" stroke-opacity="0.35" stroke-width="0.6"/>';
const COSMX =
    '<rect x="2" y="11" width="44" height="28.5" rx="1.6" fill="currentColor" fill-opacity="0.12" stroke="currentColor" stroke-width="1.1" stroke-linejoin="round"/>'
    + '<rect x="20" y="21" width="8" height="1.5" rx="0.6" fill="#60a5fa"/>'
    + '<line x1="3" y1="23.6" x2="45" y2="23.6" stroke="currentColor" stroke-width="1.1" stroke-linejoin="round" stroke-dasharray="1.4 1.4" stroke-opacity="0.7"/>'
    + '<rect x="2" y="24.5" width="44" height="12.5" fill="#0b0f14" stroke="currentColor" stroke-width="0.9"/>'
    + '<path d="M3.5 25.5H11.5V30.5H3.5" stroke="currentColor" stroke-opacity="0.35" stroke-width="0.6" fill="none"/>'
    + '<line x1="36" y1="24.5" x2="36" y2="37" stroke="currentColor" stroke-opacity="0.35" stroke-width="0.6"/>'
    + '<line x1="11.5" y1="35.4" x2="36" y2="35.4" stroke="currentColor" stroke-opacity="0.35" stroke-width="0.6"/>'
    + '<rect x="2" y="26.5" width="1.1" height="8" fill="#60a5fa"/>'
    + '<rect x="44.9" y="26.5" width="1.1" height="8" fill="#60a5fa"/>';
const MERSCOPE =
    '<rect x="2.5" y="5" width="14" height="10" rx="0.8" fill="#0b0f14" stroke="currentColor" stroke-width="0.9"/>'
    + '<rect x="3.2" y="5.7" width="12.6" height="8.6" rx="0.4" fill="#05070a"/>'
    + '<ellipse cx="6.6" cy="8" rx="2" ry="1.5" fill="currentColor" fill-opacity="0.65"/>'
    + '<ellipse cx="11.8" cy="8" rx="2" ry="1.5" fill="currentColor" fill-opacity="0.65"/>'
    + '<ellipse cx="6.6" cy="12" rx="2" ry="1.5" fill="currentColor" fill-opacity="0.65"/>'
    + '<ellipse cx="11.8" cy="12" rx="2" ry="1.5" fill="currentColor" fill-opacity="0.65"/>'
    + '<rect x="9" y="15" width="1.1" height="4" fill="#0b0f14"/>'
    + '<rect x="6.5" y="18.8" width="6" height="1.2" rx="0.3" fill="#0b0f14"/>'
    + '<rect x="4" y="40.5" width="11" height="1" fill="#0b0f14" stroke="currentColor" stroke-width="0.9"/>'
    + '<rect x="1" y="20" width="17" height="20.8" rx="2.6" fill="currentColor" fill-opacity="0.12" stroke="currentColor" stroke-width="1.1" stroke-linejoin="round"/>'
    + '<line x1="1.3" y1="25.5" x2="17.7" y2="25.5" stroke="currentColor" stroke-width="1.1" stroke-linejoin="round"/>'
    + '<rect x="8.5" y="37.6" width="2" height="1.3" rx="0.3" fill="#0b0f14"/>'
    + '<rect x="22" y="40.5" width="22" height="1" fill="#0b0f14" stroke="currentColor" stroke-width="0.9"/>'
    + '<rect x="19" y="20" width="28" height="20.8" rx="2.6" fill="currentColor" fill-opacity="0.12" stroke="currentColor" stroke-width="1.1" stroke-linejoin="round"/>'
    + '<line x1="19.3" y1="25.5" x2="46.7" y2="25.5" stroke="currentColor" stroke-width="1.1" stroke-linejoin="round"/>'
    + '<line x1="33.5" y1="20" x2="33.5" y2="25.5" stroke="currentColor" stroke-width="1.1" stroke-linejoin="round"/>'
    + '<path d="M22.5 25.5h4.5l-0.5 1.4h-3.5z" fill="none" stroke="currentColor" stroke-width="1.1" stroke-linejoin="round"/>'
    + '<path d="M36.5 25.5h4.5l-0.5 1.4h-3.5z" fill="none" stroke="currentColor" stroke-width="1.1" stroke-linejoin="round"/>'
    + '<rect x="28.5" y="37.6" width="7" height="1.3" rx="0.6" fill="#60a5fa"/>'
    + '<rect x="41" y="29" width="5.4" height="11.2" rx="1" fill="none" stroke="currentColor" stroke-width="1.1" stroke-linejoin="round"/>'
    + '<rect x="42.4" y="37.6" width="2.6" height="1" rx="0.3" fill="currentColor"/>';

export const PLATFORMS: Platform[] = [
  { id: 'xenium', label: 'Xenium', importable: true, icon: svg(XENIUM) },
  { id: 'atera', label: 'Atera', importable: true, icon: svg(ATERA) },
  { id: 'cosmx', label: 'CosMx', importable: true, icon: svg(COSMX) },
  { id: 'merscope', label: 'MERSCOPE', importable: true, icon: svg(MERSCOPE) },
  { id: 'visium', label: 'Visium', importable: true, icon: svg(visium()) },
  { id: 'visiumhd', label: 'Visium HD', importable: true, icon: svg(visiumHD()) },
  { id: 'stereoseq', label: 'Stereo-seq', importable: true, icon: svg(stereoseq()) },
];
