// A job's steps as rows, with how long each took and how far the one running
// is: a dataset's import (ui/import-batch.ts), a combine (ui/combine.ts).
import type { Job } from './jobs.ts';
import { stepRows } from './import-model.ts';

function el(tag: string, cls = '', text = ''): HTMLElement {
  const e = document.createElement(tag);
  if (cls) e.className = cls;
  if (text) e.textContent = text;
  return e;
}

// Draws them in `into`; returns how far the job is, in percent, or null for
// a job that reports no steps
export function drawJobSteps(into: HTMLElement, j: Job): number | null {
  if (!j.steps?.length) return null;
  const rows = stepRows(j.steps, Date.now() + (j.skew ?? 0));
  const done = j.steps.filter(s => s.state === 'done').length;
  const run = rows.find(r => r.state === 'running');
  into.hidden = false;
  into.replaceChildren(...rows.map(r => {
    const row = el('div', `imp-step ${r.state}`);
    row.append(el('span', 'imp-step-mark', r.mark), el('span', 'imp-step-label', r.label),
      el('span', 'imp-step-time', r.time));
    if (r.pct != null) {
      const bar = el('div', 'imp-step-bar');
      const fill = el('span');
      fill.style.width = `${r.pct}%`;
      bar.append(fill);
      row.append(bar, el('span', 'imp-step-count', r.count));
    }
    return row;
  }));
  return (100 * (done + (run?.pct ?? 0) / 100)) / j.steps.length;
}
