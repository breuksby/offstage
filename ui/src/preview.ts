// Sample states for checking the layout in a browser: ?state=call|thumbs|idle|setup|picker|left
import type { State } from "./bridge";
const icon = (c: string) => `data:image/svg+xml,${encodeURIComponent(`<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64"><rect x="6" y="6" width="52" height="52" rx="12" fill="${c}"/></svg>`)}`;
const shot = (bg: string, w = 320, h = 200) => `data:image/svg+xml,${encodeURIComponent(`<svg xmlns="http://www.w3.org/2000/svg" width="${w}" height="${h}"><rect width="100%" height="100%" fill="${bg}"/><rect width="60" height="100%" fill="#8882"/><rect x="90" y="40" width="50" height="40" rx="4" fill="#ffb3ae"/><rect x="150" y="70" width="50" height="60" rx="4" fill="#a6d0ff"/><rect x="220" y="30" width="50" height="70" rx="4" fill="#b8e6b5"/></svg>`)}`;
const base: State = {
  phase: "call", browser: { id: "com.brave.Browser.origin", name: "Brave Origin", running: true },
  accessibility: true, screenRecording: true, blocked: [], code: "abc-defg-hij", mic: "on", camera: "off", share: "live",
  screens: [{ id: -1, name: "Built-in Retina Display", builtIn: true }, { id: -2, name: "BenQ PD2700U", builtIn: false }],
  sources: [
    { id: 1, app: "Figma", icon: icon("#a259ff"), title: "Checkout flow, final review" }, { id: 2, app: "Keynote", icon: icon("#1d8cff"), title: "Quarterly review.key" },
    { id: 3, app: "Figma", icon: icon("#a259ff"), title: "Design system" }, { id: 4, app: "Finder", icon: icon("#4fb8ff"), title: "Downloads" }, { id: 5, app: "Notes", title: "A long note title that should truncate cleanly" },
  ], covered: [], selectedId: 1, liveId: 1, pending: [], thumbnails: false, visible: true, fullScreen: true, defaultSize: "full", displays: [{ id: 1, name: "Built-in Retina Display", builtIn: true }],
};
export const previews: Record<string, State> = {
  call: base,
  named: { ...base, thumbnails: true, title: "Merchant portal weekly design review" },
  long: { ...base, title: "Merchant portal weekly design review with the whole product team" },
  covered: { ...base, covered: [{ id: "com.figma.Desktop", name: "Figma" }] },
  thumbs: { ...base, thumbnails: true, screens: base.screens.map((s, i) => ({ ...s, thumb: [shot("#2b3a55"), shot("#fff", 320, 207)][i] })), sources: base.sources.map((s, i) => ({ ...s, thumb: [shot("#fff"), shot("#1e1e1e"), shot("#fff", 320, 900), shot("#f4ecd8", 900, 200)][i] })) },
  on: { ...base, camera: "on", displays: [{ id: 2, name: "BenQ PD2700U", builtIn: false }] },
  off: { ...base, share: "off", liveId: undefined, selectedId: undefined },
  offthumbs: { ...base, thumbnails: true, share: "off", liveId: undefined, selectedId: undefined },
  display: { ...base, liveId: -1, selectedId: -1 },
  starting: { ...base, share: "starting", liveId: undefined },
  startgrid: { ...base, thumbnails: true, share: "starting", liveId: undefined },
  alerts: { ...base, covered: [{ id: "com.figma.Desktop", name: "Figma" }], notice: { kind: "error", text: "Meet did not confirm the change. Check the call in Brave Origin." } },
  external: { ...base, share: "external", liveId: undefined },
  idle: { ...base, phase: "idle", browser: { id: "", name: "your browser", running: false }, code: undefined, share: "off", liveId: undefined, mic: "unknown", camera: "unknown" },
  lobby: { ...base, phase: "lobby", share: "off", liveId: undefined, selectedId: undefined },
  setup: { ...base, phase: "setup", blocked: ["Brave Origin"], code: undefined, browser: { id: "", name: "your browser", running: false }, accessibility: false, screenRecording: false, share: "off", sources: [] },
  blocked: { ...base, phase: "idle", code: undefined, browser: { id: "", name: "your browser", running: false }, blocked: ["Safari"], share: "off", liveId: undefined },
  picker: { ...base, share: "picker", liveId: undefined, mic: "off" },
  left: { ...base, phase: "left", share: "off", liveId: undefined, notice: { kind: "error", text: "Meet did not confirm the change. Check the call in Brave Origin." } },
};
