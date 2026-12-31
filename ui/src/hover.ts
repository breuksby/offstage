// Hover for a window that is never active: the app sends the pointer's place, and the control under it is marked.
let current: Element | null = null, demo: Element | null = null, point: [number, number] | null = null;

function update() {
  const at = point && document.elementFromPoint(...point);
  const card = at?.closest("[data-demo]") ?? null;   // its demo plays while the pointer is on it
  if (card !== demo) { demo?.dispatchEvent(new Event("demoend")); demo = card; card?.dispatchEvent(new Event("demostart")); }
  const next = at && (at.closest("button:not(:disabled), [role^=menuitem]") ?? null);
  if (next === current) return;
  current?.removeAttribute("data-hover");
  next?.setAttribute("data-hover", "");
  current = next;
}

window.meetDockHover = (x, y) => { point = x === undefined || y === undefined ? null : [x, y]; update(); };
if (!window.webkit?.messageHandlers?.dock) {   // a normal browser, for checking the layout
  addEventListener("pointermove", (e) => window.meetDockHover?.(e.clientX, e.clientY));
  document.documentElement.addEventListener("pointerleave", () => window.meetDockHover?.());
}
window.addEventListener("scroll", update, true);
new MutationObserver(update).observe(document.body, { childList: true, subtree: true });
