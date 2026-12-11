// The benchmark's pan leg (benchmark `path = "pan"`): hand panning at the
// fitted view, driven through deck.gl's controller with mouse events, as a
// hand would. Each stroke drags the view, then the mouse moves back with no
// button held (deck.gl's hover, ui/cell-hover.ts) and rests (the cell
// tooltip's lookup). Events come on a timer, like a mouse, not once a frame,
// and are timed from when they were due: an event a busy main thread holds
// back counts its wait, as the user feels it.

/** A drag by (dx, dy), as fractions of the canvas's shorter side */
export interface Stroke { dx: number; dy: number }
// Left, up, right, down, then diagonally out and back: the view ends where it began
export const PAN_STROKES: Stroke[] = [
  { dx: -0.4, dy: 0 }, { dx: 0, dy: -0.4 }, { dx: 0.4, dy: 0 }, { dx: 0, dy: 0.4 },
  { dx: -0.3, dy: -0.3 }, { dx: 0.3, dy: 0.3 },
];
export const DRAG_MS = 900;   // a stroke's drag
export const BACK_MS = 300;   // the mouse moving back, no button held
export const REST_MS = 500;   // the mouse still: the tooltip looks up its cell
export const EVENT_MS = 8;    // a mouse event this often (125 Hz)
const STROKE_MS = DRAG_MS + BACK_MS + REST_MS;

export const panDuration = (strokes: Stroke[] = PAN_STROKES): number => strokes.length * STROKE_MS;

export type PanPhase = 'drag' | 'back' | 'rest' | 'done';

/** Where the pointer is at `t` ms, in pixels from the anchor (where each
 *  drag starts), for a canvas whose shorter side is `side` pixels */
export function panAt(t: number, side: number, strokes: Stroke[] = PAN_STROKES):
    { phase: PanPhase; stroke: number; x: number; y: number } {
  const i = Math.floor(t / STROKE_MS);
  if (t < 0 || i >= strokes.length) return { phase: 'done', stroke: strokes.length, x: 0, y: 0 };
  const s = strokes[i], u = t - i * STROKE_MS;
  const ex = s.dx * side, ey = s.dy * side;
  if (u < DRAG_MS) {
    // eased in and out, as a hand moves
    const f = u / DRAG_MS, e = f * f * (3 - 2 * f);
    return { phase: 'drag', stroke: i, x: ex * e, y: ey * e };
  }
  if (u < DRAG_MS + BACK_MS) {
    const f = (u - DRAG_MS) / BACK_MS;
    return { phase: 'back', stroke: i, x: ex * (1 - f), y: ey * (1 - f) };
  }
  return { phase: 'rest', stroke: i, x: 0, y: 0 };
}

/** Sends the pan's mouse events to `canvas`, from `start()` on */
export class PanDriver {
  private timer = 0;
  private t0 = 0;
  private slot = -1;
  private down = false;
  private last = { x: 0, y: 0 };
  /** When each drag move that has not been drawn yet was due */
  pending: number[] = [];
  /** ms from a drag move being due to the first deck.gl draw after it was sent */
  input_ms: number[] = [];
  phase: PanPhase = 'rest';

  constructor(private canvas: HTMLCanvasElement, private strokes: Stroke[] = PAN_STROKES) {}

  start(now: number): void {
    this.t0 = now;
    this.timer = window.setInterval(() => this.step(performance.now()), EVENT_MS / 2);
  }

  stop(): void {
    clearInterval(this.timer);
    if (this.down) this.send('up', this.last.x, this.last.y);
    this.down = false;
  }

  /** deck.gl drew at `now`: the drag moves sent before it are on screen */
  drew(now: number): void {
    for (const due of this.pending) this.input_ms.push(now - due);
    this.pending = [];
  }

  private step(now: number): void {
    const t = now - this.t0;
    const slot = Math.floor(t / EVENT_MS);
    if (slot === this.slot) return;
    // Missed slots (a busy main thread) make one event, due at the first
    const due = this.t0 + (this.slot + 1) * EVENT_MS;
    this.slot = slot;
    const r = this.canvas.getBoundingClientRect();
    const p = panAt(t, Math.min(r.width, r.height), this.strokes);
    this.phase = p.phase;
    if (p.phase === 'drag') {
      if (!this.down) { this.send('down', 0, 0); this.down = true; }
      this.send('move', p.x, p.y, 1);
      this.pending.push(due);
    } else {
      if (this.down) { this.send('up', this.last.x, this.last.y); this.down = false; }
      if (p.phase === 'back') this.send('move', p.x, p.y, 0);
    }
    if (p.phase === 'done') clearInterval(this.timer);
  }

  // A pointer event and its mouse event, as a browser sends them, at (x, y)
  // pixels from the canvas's center
  private send(kind: 'down' | 'move' | 'up', x: number, y: number, buttons = 0): void {
    this.last = { x, y };
    const r = this.canvas.getBoundingClientRect();
    const at = { bubbles: true, cancelable: true, button: 0, clientX: r.left + r.width / 2 + x,
      clientY: r.top + r.height / 2 + y, buttons: kind === 'down' ? 1 : kind === 'up' ? 0 : buttons };
    const pointer = { ...at, pointerType: 'mouse', pointerId: 1, isPrimary: true };
    this.canvas.dispatchEvent(new PointerEvent(`pointer${kind}`, pointer));
    this.canvas.dispatchEvent(new MouseEvent(`mouse${kind}`, at));
  }
}
