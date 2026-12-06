// Builds an outline level of a polygon tile off the main thread
// (data/poly-levels.ts): the outlines simplified at `tol` (none at 0) and
// their triangles.
import { simplifyPolygons } from './simplify.ts';
import { triangulate } from './triangulate.ts';

self.onmessage = ({ data }: MessageEvent) => {
  const { id, tol, length, positions, startIndices } = data;
  try {
    const p = tol > 0 ? simplifyPolygons({ length, positions, startIndices }, tol) : { length, positions, startIndices };
    const indices = triangulate(p);
    const transfer: ArrayBuffer[] = [indices.buffer as ArrayBuffer];
    if (tol > 0) transfer.push(p.positions.buffer as ArrayBuffer, p.startIndices.buffer as ArrayBuffer);
    (self as any).postMessage({ id, length: p.length, positions: tol > 0 ? p.positions : null,
      startIndices: tol > 0 ? p.startIndices : null, indices }, transfer);
  } catch (e: any) {
    (self as any).postMessage({ id, error: String(e?.message ?? e) });
  }
};
