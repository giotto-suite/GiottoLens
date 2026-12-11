import { describe, it, expect } from 'vitest';
import { quantile, sceneOf, pathSteps, pathDuration, poseAt, summarize, framesColumns, toCsv,
  BENCH_PATH, PATH_START, type Frame, type RunRecord } from '../../perf/stats.ts';

const frame = (o: Partial<Frame>): Frame => ({ t: 0, frame_ms: 16, render_ms: 1, attr_ms: 0, swaps: 0, levels_pending: 0, moving: 0, zoom: 0, outlined: 0,
  vertices: 0, dots: 0, tx_points: 0, lod_um: 0, lod_px: 0, tiles_visible: 1, tiles_loaded: 1, pending: 0, coverage: 1,
  cache_mb: 0, heap_mb: 100, ...o });

describe('quantile', () => {
  it('interpolates between ranks and skips non-finite values', () => {
    expect(quantile([1, 2, 3, 4], 0.5)).toBe(2.5);
    expect(quantile([5, NaN, 1], 1)).toBe(5);
    expect(quantile([], 0.5)).toBeNaN();
  });
});

describe('sceneOf', () => {
  it('counts cells with polygons, vertices, dots and transcripts by layer id', () => {
    const s = sceneOf([
      { id: 'poly-line-1', props: { data: { length: 3 } } },
      { id: 'poly-fill-1', props: { data: { length: 3, attributes: { getPolygon: { value: new Float32Array(24) } } } } },
      { id: 'poly-fill-2', props: { data: { length: 2, attributes: { getPolygon: { value: new Float32Array(10) } } } } },
      { id: 'cell-centroids-4', props: { data: { length: 7 } } },
      { id: 'cell-circles', props: { data: { length: 5 } } },
      { id: 'tx-transcripts:3', props: { data: { length: 100 } } },
      null,
    ]);
    expect(s).toEqual({ outlined: 5, vertices: 17, dots: 12, tx_points: 100, layers: 6 });
  });
});

describe('camera path', () => {
  const steps = pathSteps();
  it('runs the legs one after another', () => {
    expect(steps).toHaveLength(BENCH_PATH.length);
    expect(steps[0].from).toEqual(PATH_START);
    expect(steps[1].t0).toBe(steps[0].end);
    expect(pathDuration(steps)).toBe(12100);
    expect(pathDuration(pathSteps(undefined, undefined, 2))).toBe(6050);
  });
  it('moves linearly, then stops', () => {
    const mid = poseAt(steps, 375);
    expect(mid.moving).toBe(true);
    expect(mid.pose.dz).toBeCloseTo(3);
    const stop = poseAt(steps, 1000);
    expect(stop).toMatchObject({ moving: false, step: 0, done: false });
    expect(stop.pose).toEqual(BENCH_PATH[0].to);
    expect(poseAt(steps, 30000)).toMatchObject({ done: true, moving: false });
  });
});

describe('summarize', () => {
  it('sums up the frames of a run', () => {
    const run: RunRecord = {
      frames: [frame({ t: 0 }), frame({ t: 20, frame_ms: 20, moving: 1, outlined: 10, vertices: 200, coverage: 0.5, lod_um: 2 }),
        frame({ t: 80, frame_ms: 60, moving: 1, outlined: 20, vertices: 300, coverage: 1, lod_um: 1 }),
        frame({ t: 96, frame_ms: 16 })],
      holds: [120, NaN], final_settle_ms: 40, requests: 3, bytes: 2 * 1048576, request_ms: [10, 30],
      deck_cpu_ms: [2, 4], deck_gpu_ms: [1], gpu_mb: [50, 60], cold: true, speed: 1, mode: 'outlines', tile_cache: false, long_tasks: 2, long_task_ms: 130,
      path: 'pan', input_ms: [10, 20, 30], lookup_ms: [0.5], pan_px: 400,
    };
    const s = summarize(run);
    expect(s).toMatchObject({ path: 'pan', frame_ms_moving_max: 60, long_frames_moving_33: 1, input_events: 3,
      input_ms_p50: 20, input_ms_max: 30, lookups: 1, lookup_ms_max: 0.5, pan_px: 400 });
    expect(s).toMatchObject({ frames: 4, frame_ms_max: 60, long_frames_50: 1, long_frames_33: 1, outlined_max: 20,
      vertices_max: 300, vertices_per_cell: 17.5, coverage_moving: 0.75, incomplete_frames_pct: 50,
      settle_ms_mean: 120, stops_not_settled: 1, requests: 3, mb_fetched: 2, deck_cpu_ms: 3, gpu_mb_max: 60,
      lod_levels_um: '0 1 2', cold: true, mode: 'outlines', tile_cache: false, long_tasks: 2, long_task_ms: 130 });
  });
});

describe('framesColumns and toCsv', () => {
  it('writes frames as columns and rows as CSV', () => {
    const cols = framesColumns([frame({ t: 1 }), frame({ t: 2 })]);
    expect(cols.t).toEqual([1, 2]);
    expect(toCsv([{ a: 1, b: 'x,y' }, { a: NaN, b: 'z' }])).toBe('a,b\n1,"x,y"\nNA,z\n');
  });
});
