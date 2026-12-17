import { describe, it, expect } from 'vitest';
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { initJ2K, decodeJ2K } from '../../data/j2k.ts';
import { defaultContrast, contrastHistogram, sampleTiles, imageKind, layoutProblem, fillPerSample } from '../../data/images.ts';

const require = createRequire(import.meta.url);
initJ2K({ wasmBinary: readFileSync(require.resolve('@cornerstonejs/codec-openjpeg/decodewasm')) });

describe('JPEG-2000 tiles', () => {
  it('decode exactly (a lossless 16-bit codestream written by GDAL)', async () => {
    const bytes = new Uint8Array(readFileSync(new URL('../fixtures/gradient-200x120.j2k', import.meta.url)));
    const f = await decodeJ2K(bytes);
    expect([f.width, f.height, f.bitsPerSample]).toEqual([200, 120, 16]);
    const px = new Uint16Array(f.data);
    // The pattern R wrote, row by row
    let wrong = 0;
    for (let y = 0; y < 120; y++)
      for (let x = 0; x < 200; x++)
        if (px[y * 200 + x] !== (x * 7 + y * 13) % 4096 + (x >= 100 && y < 40 ? 30000 : 0)) wrong++;
    expect(wrong).toBe(0);
  });

  it('reject what is not a codestream', async () => {
    await expect(decodeJ2K(new Uint8Array(64))).rejects.toThrow();
  });
});

describe('default contrast', () => {
  it('spans the nonzero pixels, ignoring empty slide', () => {
    const data = new Uint16Array(10000);
    for (let i = 5000; i < 10000; i++) data[i] = 100 + (i % 1000);
    const { contrast, domain } = defaultContrast(data, 'Uint16');
    expect(contrast[0]).toBeGreaterThanOrEqual(100);
    expect(contrast[0]).toBeLessThan(110);
    expect(contrast[1]).toBeGreaterThan(1090);
    expect(domain).toEqual([0, 2198]);
  });

  it('handles an empty image', () => {
    expect(defaultContrast(new Uint8Array(16), 'Uint8').contrast).toEqual([0, 1]);
  });
});

describe('contrast histogram', () => {
  it('counts nonzero pixels in equal bins across the domain, on a log scale', () => {
    // 0 is empty slide; 1000 pixels at 10, 10 at 50, 1 at 99 (the top bin)
    const data = new Uint16Array(2000);
    data.fill(10, 0, 1000); data.fill(50, 1000, 1010); data[1010] = 99;
    const h = contrastHistogram(data, [0, 100], 10);
    expect(h).toHaveLength(10);
    expect(h[1]).toBe(1);                                   // the peak, 10 in [10, 20)
    expect(h[5]).toBeCloseTo(Math.log1p(10) / Math.log1p(1000));
    expect(h[9]).toBeCloseTo(Math.log1p(1) / Math.log1p(1000));
    expect(h[0]).toBe(0);                                   // zeros are not counted
    expect(h[3]).toBe(0);
  });

  it('puts values past the domain in its end bins, and is flat with nothing to count', () => {
    const h = contrastHistogram(Float32Array.from([-5, 500]), [0, 100], 4);
    expect(h).toEqual([0, 0, 0, 1]);                        // -5 is not counted (not > 0)
    expect(contrastHistogram(new Uint8Array(8), [0, 255], 4)).toEqual([0, 0, 0, 0]);
    expect(contrastHistogram(Uint8Array.from([3]), [5, 5], 4)).toEqual([0, 0, 0, 0]);
  });
});

describe('full-resolution tiles sampled for contrast', () => {
  // A 4 x 4 overview of a 4096 x 4096 image in 1024 tiles: one overview
  // pixel per tile. Left half empty slide, right half tissue, brighter below
  const small = new Uint16Array([0, 0, 50, 60, 0, 0, 70, 80, 0, 0, 90, 100, 0, 0, 110, 120]);

  it('picks tissue tiles at or above the median, spread in reading order', () => {
    expect(sampleTiles(small, 4, 4, 4096, 4096, 1024, 2)).toEqual([[3, 2], [3, 3]]);
    expect(sampleTiles(small, 4, 4, 4096, 4096, 1024, 8)).toEqual([[2, 2], [3, 2], [2, 3], [3, 3]]);
  });

  it('maps tile centres onto a coarser overview, including a partial last tile', () => {
    // 2 x 2 overview of a 3000 x 3000 image: tile 2 (pixels 2048-2999) centres
    // past the middle, on the second overview column and row
    expect(sampleTiles(new Uint16Array([0, 0, 0, 9]), 2, 2, 3000, 3000, 1024, 8)).toEqual([[1, 1], [2, 1], [1, 2], [2, 2]]);
  });

  it('gives no tiles for an empty overview', () => {
    expect(sampleTiles(new Uint16Array(16), 4, 4, 4096, 4096, 1024, 8)).toEqual([]);
  });
});

describe('image kind from TIFF tags', () => {
  const fd = (spp: number, bits: number, pi: number, fmt?: number) =>
    ({ SamplesPerPixel: spp, BitsPerSample: Array(spp).fill(bits), PhotometricInterpretation: pi, SampleFormat: fmt && [fmt] });
  it('takes 8-bit RGB and YCbCr (JPEG) with 3 or 4 samples as colour', () => {
    expect(imageKind(fd(3, 8, 2))).toBe('rgb');
    expect(imageKind(fd(3, 8, 6))).toBe('rgb');
    expect(imageKind(fd(4, 8, 2))).toBe('rgb');
  });
  it('takes one sample of a known type as a channel', () => {
    expect(imageKind(fd(1, 16, 1))).toBe('channel');
    expect(imageKind(fd(1, 8, 0))).toBe('channel');
    expect(imageKind(fd(1, 32, 1, 3))).toBe('channel');
  });
  it('says why it cannot show the rest', () => {
    expect(imageKind(fd(3, 16, 2))).toEqual({ error: '16-bit RGB is not supported; only 8-bit' });
    expect(imageKind(fd(3, 8, 1))).toHaveProperty('error', expect.stringMatching(/not RGB/));
    expect(imageKind(fd(1, 8, 3))).toHaveProperty('error', expect.stringMatching(/palette/));
    expect(imageKind(fd(1, 64, 1, 3))).toHaveProperty('error', expect.stringMatching(/64-bit/));
  });
});

describe('layouts that cannot be read by tile', () => {
  it('refuses large images in strips or without a pyramid', () => {
    expect(layoutProblem(46543, 28048, false, 1)).toMatch(/in strips, not tiles/);
    expect(layoutProblem(46543, 28048, true, 1)).toMatch(/without a pyramid/);
  });
  it('accepts pyramids, and small images whatever their layout', () => {
    expect(layoutProblem(46543, 28048, true, 8)).toBeNull();
    expect(layoutProblem(2000, 1500, false, 1)).toBeNull();
    expect(layoutProblem(4096, 4096, true, 1)).toBeNull();
  });
});

describe('per-sample tags', () => {
  it('take their one value for every sample (SampleFormat written once for RGB)', () => {
    const fd = fillPerSample({ SamplesPerPixel: 3, PhotometricInterpretation: 2, BitsPerSample: new Uint16Array([8, 8, 8]), SampleFormat: new Uint16Array([1]) });
    expect(fd.SampleFormat).toEqual([1, 1, 1]);
    expect(Array.from(fd.BitsPerSample)).toEqual([8, 8, 8]);
    expect(fillPerSample({ SamplesPerPixel: 1, BitsPerSample: [16] }).SampleFormat).toBeUndefined();
    expect(imageKind(fd)).toBe('rgb');
  });
});
