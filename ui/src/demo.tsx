import { type ReactNode, useEffect, useRef, useState } from "react";
import type { Source, State } from "./bridge";

/** Pictures of public web pages and app icons, made for the setup page. No real window of the user is in them. */
const files = import.meta.glob<string>("./assets/demo/*", { eager: true, import: "default", query: "?url" });
const file = (name: string) => files[`./assets/demo/${name}`];
const app = (id: number, app: string, title: string, icon: string, thumb = icon): Source => ({ id, app, title, icon: file(`icon-${icon}.png`), thumb: file(`${thumb}.jpg`) });

const base: State = {
  phase: "call", browser: { id: "", name: "your browser", running: true }, accessibility: true, screenRecording: true, blocked: [], title: "Weekly design review",
  mic: "on", camera: "on", share: "live", thumbnails: false, visible: true, fullScreen: true, defaultSize: "full", displays: [], covered: [], pending: [], selectedId: 3, liveId: 3,
  screens: [{ id: -1, name: "Built-in display", builtIn: true, thumb: file("desk1.jpg") }, { id: -2, name: "Studio display", builtIn: false, thumb: file("desk2.jpg") }],
  sources: [app(1, "Brave Browser", "Graphic design", "brave"), app(2, "Claude", "Claude", "claude"), app(3, "Figma", "Museum app", "figma"), app(4, "Figma", "Sprint retro", "figma", "figjam"),
    app(5, "Safari", "Interface Guidelines", "safari"), app(6, "Slack", "marketing-campaign", "slack")],
};
export const controlDemo = base;
export const shareDemo: State = { ...base, thumbnails: true };

type Stage = {
  wait: (ms: number) => Promise<void>;
  point: (selector: string) => Promise<void>;   // moves the pointer onto a control
  press: () => Promise<void>;
  scroll: (selector: string, ms?: number) => Promise<void>;   // brings a row to the middle of the list
  set: (change: Partial<State>) => void;
};

/** Mutes and unmutes, then turns the camera off and on. The demos leave out the loading states. */
export async function controlScript({ wait, point, press, set }: Stage) {
  const flip = async (key: "mic" | "camera", to: "on" | "off") => { await press(); set({ [key]: to }); await wait(1000); };
  await point("footer button:nth-child(1)"); await flip("mic", "off"); await flip("mic", "on");
  await point("footer button:nth-child(2)"); await flip("camera", "off"); await flip("camera", "on");
}

/** Scrolls through the windows, and shares another one with one click. */
export async function shareScript({ wait, point, press, scroll, set }: Stage) {
  const share = async (id: number) => { await point(`[data-source="${id}"]`); await press(); set({ selectedId: id, liveId: id }); await wait(1500); };
  await scroll('[data-source="6"]', 1500); await wait(300); await share(6);
  await scroll('[data-source="1"]', 1700); await wait(300); await share(2);
  await scroll('[data-source="3"]', 900); await wait(200); await share(3);
}

const scale = 0.74;
const middle = 0.58;   // rows stop a little below the middle, away from the fade at the top

/**
 * Offstage's real interface, playing by itself while the pointer is on the card around it (see hover.ts), and still at other times.
 * `inert` keeps clicks and the keyboard out of it.
 */
export function Demo({ start, script, rest, className, label, children }: { start: State; script: (s: Stage) => Promise<void>; rest?: string; className: string; label: string; children: (s: State) => ReactNode }) {
  const box = useRef<HTMLDivElement>(null), arrow = useRef<HTMLDivElement>(null);
  const [state, setState] = useState(start);

  useEffect(() => {
    const el = box.current, card = el?.closest("[data-demo]"), pointer = arrow.current;
    if (!el || !card || !pointer) return;
    let run = 0, marked: Element | null = null;
    const list = () => el.querySelector<HTMLElement>("[data-slot=scroll-area-viewport]");
    const goal = (selector: string) => {
      const v = list(), row = el.querySelector(selector);
      if (!v || !row) return 0;
      const a = v.getBoundingClientRect(), b = row.getBoundingClientRect();
      return Math.max(0, Math.min(v.scrollHeight - v.clientHeight, v.scrollTop + (b.top + b.height / 2 - a.top - a.height * middle) / scale));
    };
    const mark = (to: Element | null) => { marked?.removeAttribute("data-hover"); marked = to; to?.setAttribute("data-hover", ""); };
    const settle = () => { const v = list(); if (v && rest) v.scrollTop = goal(rest); };
    const stop = () => { run++; mark(null); pointer.style.opacity = "0"; setState(start); settle(); };
    const play = async () => {
      if (matchMedia("(prefers-reduced-motion: reduce)").matches) return;
      const mine = ++run;
      const wait = (ms: number) => new Promise<void>((ok, no) => setTimeout(() => (mine === run ? ok() : no("stopped")), ms));
      const stage: Stage = {
        wait,
        set: (change) => setState((s) => ({ ...s, ...change })),
        point: async (selector) => {
          const to = el.querySelector(selector), a = el.getBoundingClientRect(), b = to?.getBoundingClientRect();
          if (!b) return;
          mark(null);
          pointer.style.translate = `${b.left + b.width * 0.55 - a.left}px ${b.top + b.height * 0.5 - a.top}px`;
          await wait(620); mark(to); await wait(180);
        },
        press: async () => { pointer.style.scale = "0.8"; await wait(110); pointer.style.scale = "1"; await wait(60); },
        scroll: async (selector, ms = 1200) => {
          const v = list(), from = v?.scrollTop ?? 0, to = goal(selector), t0 = performance.now();
          mark(null);
          while (v) {
            const t = Math.min(1, (performance.now() - t0) / ms);
            v.scrollTop = from + (to - from) * (t < 0.5 ? 4 * t ** 3 : 1 - (-2 * t + 2) ** 3 / 2);
            if (t === 1) break;
            await new Promise(requestAnimationFrame);
            if (mine !== run) throw "stopped";
          }
        },
      };
      pointer.style.translate = `${el.clientWidth * 0.72}px ${el.clientHeight * 0.6}px`;
      pointer.style.opacity = "1";
      try { await wait(350); while (true) { await script(stage); await wait(500); } } catch (e) { if (e !== "stopped") throw e; }
    };
    settle();
    card.addEventListener("demostart", play); card.addEventListener("demoend", stop);
    return () => { run++; card.removeEventListener("demostart", play); card.removeEventListener("demoend", stop); };
  }, [start, script, rest]);

  return (
    <div aria-label={label} className="demo relative h-45 overflow-hidden rounded-t-[15px]" inert ref={box} role="img">
      <div className={`absolute left-1/2 w-[332px] overflow-hidden rounded-2xl bg-black ring-1 ring-white/12 ${className}`} style={{ marginLeft: -166, scale: `${scale}` }}>{children(state)}</div>
      <div className="demo-pointer absolute top-0 left-0" ref={arrow}>
        <svg aria-hidden="true" height="20" viewBox="0 0 16 20" width="16"><path d="M1.5 1.2v14.6l3.6-3.3 2.4 5.6 2.7-1.2-2.4-5.4h4.9z" fill="#000" stroke="#fff" strokeLinejoin="round" strokeWidth="1.3" /></svg>
      </div>
    </div>
  );
}
