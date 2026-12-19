// adr/0045: a giottoMulti's tiles are each in their sample's own coordinates. R places
// every sample in the one frame the viewer shows and gives each placed tile
// `m`, [a, b, c, d, e, f]: x' = a x + b y + c, y' = d x + e y + f. What a
// tile decodes is moved through it, in place, before anything else reads it.
export function placePositions(pos: Float32Array, m?: number[] | null): void {
  if (!m) return;
  const [a, b, c, d, e, f] = m;
  for (let i = 0; i < pos.length; i += 2) {
    const x = pos[i], y = pos[i + 1];
    pos[i]     = a * x + b * y + c;
    pos[i + 1] = d * x + e * y + f;
  }
}
