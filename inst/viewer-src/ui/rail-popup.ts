// One popup beside the tools rail at a time. The rail's popups (info, jobs,
// the save form, the modules menu, the Data flyout) open at the same spot, to
// the rail's right, so a second one would land on the first. Each claims the
// spot when it opens, which closes the one there, and gives it back when it
// closes. closeRailPopup() closes whichever is open (a dialog opening).

let holder: (() => void) | null = null;

// `close` is the popup's own close, the same function each time: it is how
// release() knows the popup giving the spot back is the one holding it
export function claimRail(close: () => void): void {
  if (holder === close) return;
  const prev = holder;
  holder = close;
  prev?.();
}

export function releaseRail(close: () => void): void {
  if (holder === close) holder = null;
}

export function closeRailPopup(): void {
  const h = holder;
  holder = null;
  h?.();
}

// For the tests
export function railHolder(): (() => void) | null { return holder; }
