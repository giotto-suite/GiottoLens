// One render per animation frame, however many changes asked for one, of
// every open spatial view.
import { spatialViews } from '../spatial/current.ts';
import { store } from '../core/store.ts';
import { renderLayers } from './render.js';
import { noteRender } from '../perf/hooks.ts';
import { updateOverview } from '../ui/overview.ts';
import { noteThumbnail } from '../ui/thumbnail.ts';

let _pending = false;
export function requestRender() {
  if (_pending) return;
  _pending = true;
  requestAnimationFrame(() => {
    _pending = false;
    // A view behind another tab has no size: it catches up when shown (its
    // resize observer asks for a render)
    for (const view of spatialViews()) {
      if (!view.root.clientWidth) continue;
      const t0 = performance.now();
      renderLayers(view);
      noteRender(performance.now() - t0);
      updateOverview(view);
    }
    noteThumbnail();
  });
}

// Every store change may change what is drawn
export function initRenderScheduler() {
  store.subscribe(requestRender);
}
