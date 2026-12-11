// The length the spatial view's scale bar shows at `zoom`, in microns (data
// units): the smallest of 1, 2, 5 or 10 times a power of ten drawn at least
// 80 px wide. ui/dom.js draws the bar with it; preference
// polygon_render_distance is compared with it (render/marks.ts).
export function scaleBarMicrons(zoom: number): number {
  const pxPerMicron = Math.pow(2, zoom);
  const exp = Math.pow(10, Math.floor(Math.log10(100 / pxPerMicron)));
  return [1, 2, 5, 10].map(x => x * exp).find(x => x * pxPerMicron >= 80) ?? exp * 10;
}
