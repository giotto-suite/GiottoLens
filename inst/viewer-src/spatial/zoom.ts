// The zoom the spatial view's + and - buttons and keys go to (spatial/view.ts).
// A step is one doubling: deck.gl's orthographic zoom is log2 of the scale.

/** The view state `steps` doublings from `vs` (negative: out), within its
 *  minZoom and maxZoom; the centre stays where it is */
export function zoomedBy<T extends { zoom: number; minZoom?: number; maxZoom?: number }>(vs: T, steps: number): T {
  const zoom = Math.min(vs.maxZoom ?? Infinity, Math.max(vs.minZoom ?? -Infinity, vs.zoom + steps));
  return { ...vs, zoom };
}
