import type { Icon } from "./components/icons";

export type Toggle = "on" | "off" | "unknown";
export type Source = { id: number; app: string; title: string; thumb?: string; icon?: string; fallback?: Icon };
export type State = {
  phase: "setup" | "idle" | "lobby" | "call" | "left";
  browser: { id: string; name: string; running: boolean };
  accessibility: boolean;
  screenRecording: boolean;
  blocked: string[];
  code?: string;
  title?: string;
  mic: Toggle;
  camera: Toggle;
  share: "off" | "starting" | "picker" | "live" | "external";
  screens: { id: number; name: string; builtIn: boolean; thumb?: string }[];   // ids are negative
  sources: Source[];
  covered: { id: string; name: string }[];
  selectedId?: number;
  liveId?: number;
  pending: string[];
  thumbnails: boolean;
  visible: boolean;
  fullScreen: boolean;   // joins full-screen apps as a split
  defaultSize: Size;
  displays: { id: number; name: string; builtIn: boolean }[];
  notice?: { kind: "error" | "warning" | "info"; text: string };
};
/** The sizes to open with. The bar is left out, it is only reached by its handle. */
export type Size = "full" | "compact" | "minimal";
export type Action =
  | { type: "defaultSize"; size: Size }
  | { type: "ready" | "mic" | "camera" | "stopShare" | "leave" | "rejoin" | "openMeet" | "makeRoom" | "dismiss" }
  | { type: "grantAccessibility" | "grantScreen" | "showApp" }
  | { type: "peek"; reason: "pick" | "alert" }
  | { type: "source" | "display"; id: number }
  | { type: "author" }
  | { type: "thumbnails" | "visible" | "fullScreen"; on: boolean };

declare global {
  interface Window {
    webkit?: { messageHandlers?: { dock?: { postMessage(m: Action): void } } };
    meetDockHover?: (x?: number, y?: number) => void;
    meetDockReceive?: (s: State) => void;
    meetDockPreview?: (image: string | null) => void;
  }
}
export const send = (a: Action) => window.webkit?.messageHandlers?.dock?.postMessage(a);
