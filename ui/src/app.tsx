import { type ReactNode, useEffect, useId, useRef, useState } from "react";
import { BrowserIcon, CameraIcon, CameraOffIcon, CloseIcon, DisplayIcon, DotsIcon, type Icon, LaptopIcon, LeaveIcon, LiveIcon, MicIcon, MicOffIcon, ShareIcon, StopShareIcon, UnlockIcon, WarningIcon } from "@/components/icons";
import { Alert, AlertAction, AlertDescription } from "@/components/ui/alert";
import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { Card, CardPanel } from "@/components/ui/card";
import { Empty, EmptyContent, EmptyDescription, EmptyHeader, EmptyTitle } from "@/components/ui/empty";
import { Menu as MenuPrimitive } from "@base-ui/react/menu";
import { Menu, MenuItem, MenuPopup, MenuSeparator, MenuTrigger } from "@/components/ui/menu";
import { ShakeWrapper } from "@/components/shake-wrapper";
import { ScrollArea } from "@/components/ui/scroll-area";
import { Spinner } from "@/components/ui/spinner";
import { Tabs, TabsList, TabsTab } from "@/components/ui/tabs";
import { type Size, type Source, type State, send } from "./bridge";
import { previews } from "./preview";
import { version } from "../package.json";
import meetLogo from "./assets/google-meet.png";
import { controlDemo, controlScript, Demo, shareDemo, shareScript } from "./demo";

const initial = import.meta.env.DEV ? previews[new URLSearchParams(location.search).get("state") ?? "call"] : undefined;

/** The window only ever has one of these sizes, so the layout follows it. The bar is minimal lying down. */
function useSize() {
  const read = () => (innerHeight < 90 && innerWidth > innerHeight ? "bar" : innerWidth < 120 ? "minimal" : innerWidth < 250 ? "compact" : "full");
  const [size, setSize] = useState(read);
  useEffect(() => {
    const on = () => setSize(read());
    addEventListener("resize", on);
    return () => removeEventListener("resize", on);
  }, []);
  return size;
}

export function App() {
  const size = useSize();
  const [state, setState] = useState<State | undefined>(initial);
  const [shake, setShake] = useState(0);   // goes up when Share is clicked before a window is picked
  useEffect(() => {
    window.meetDockReceive = setState;
    send({ type: "ready" });
  }, []);
  if (!state) return null;
  const inCall = state.phase === "call";
  // The smallest size has no list. The dock opens for the pick, and the shake waits until the list is there.
  const small = size === "bar" ? bar : size === "minimal" ? smallest : undefined;
  if (small && !inCall) return <Resting layout={small} state={state} />;
  if (small) return <Controls onShare={() => { send({ type: "peek", reason: "pick" }); setTimeout(() => setShake((n) => n + 1), 250); }} small={small} state={state} />;
  return (
    <div className="flex h-full flex-col bg-background">
      <Header state={state} />
      {!inCall && <Notices state={state} />}
      <main className="min-h-0 flex-1">
        {state.phase === "setup" ? <Setup state={state} /> : inCall ? <Sources compact={size === "compact"} shake={shake} state={state} /> : <Waiting state={state} />}
      </main>
      {inCall && <Controls onShare={() => setShake((n) => n + 1)} state={state} />}
    </div>
  );
}

/** In the half-width dock the button goes under the text. */
// Nested corners share one center: the outer radius is the inner radius plus the gap between them.
const narrowAlert = "rounded-[19px] compact:rounded-[17px] compact:block compact:px-3 compact:py-2.5";

/** Messages show below the top wave during a call, and under the header at other times. */
function Notices({ state }: { state: State }) {
  const box = useRef<HTMLDivElement>(null);
  const text = state.notice?.text;
  useEffect(() => { if (text) box.current?.scrollIntoView({ block: "nearest" }); }, [text]);   // the list may be scrolled down
  const covered = state.phase === "setup" ? [] : state.covered;
  if (!state.notice && covered.length === 0) return null;
  return (
    <div className="flex flex-col gap-2 px-4 pb-3 compact:px-3" ref={box}>
      {state.notice && (
        <Alert className={narrowAlert} variant={state.notice.kind}>
          <AlertDescription>{state.notice.text}</AlertDescription>
          <AlertAction className="compact:mt-2">
            <Button aria-label="Dismiss" onClick={() => send({ type: "dismiss" })} size="icon-xs" variant="ghost"><CloseIcon className="size-2.5" /></Button>
          </AlertAction>
        </Alert>
      )}
      {covered.length > 0 && (
        <Alert className={narrowAlert}>
          <AlertDescription>{covered.map((a) => a.name).join(", ")} {covered.length > 1 ? "run" : "runs"} behind Offstage.</AlertDescription>
          <AlertAction className="compact:mt-2"><Button className={outlineHover} onClick={() => send({ type: "makeRoom" })} size="xs" variant="outline">Make room</Button></AlertAction>
        </Alert>
      )}
    </div>
  );
}

/** The menu's own text is sized for wide pages. Here it matches the window list. */
const menuText = "min-h-7 rounded-lg text-sm text-foreground/80 hover:bg-accent data-highlighted:text-foreground/90";

function Divider() {
  return <MenuSeparator className="my-1.5 flex h-1.5 bg-transparent"><WaveLine /></MenuSeparator>;
}

/** What is near the menu gets blurrier and darker the closer it is. Its styles are in index.css. */
function Halo() {
  return <MenuPrimitive.Backdrop className="halo"><i /><i /><i /><i /><i /></MenuPrimitive.Backdrop>;
}

/** `again` also reports a click on the option that is already picked. */
function Choice({ label, short = label, options, value, onPick, again }: { again?: boolean; label: string; short?: string; options: string[]; value: string; onPick: (v: string) => void }) {
  return (
    <Tabs className="gap-1 p-1 not-first:mt-1.5" onValueChange={onPick} value={value}>
      <p aria-hidden="true" className="px-1 text-muted-foreground text-xs"><span className="compact:hidden">{label}</span><span className="hidden compact:inline">{short}</span></p>
      <TabsList aria-label={label} className="w-full rounded-[12px] text-muted-foreground *:data-[slot=tab-indicator]:rounded-[10px]" size="sm">
        {options.map((o) => <TabsTab className="basis-0 rounded-[10px] text-xs compact:px-0 data-active:text-foreground/80 sm:text-xs" key={o} onClick={() => again && o === value && onPick(o)} value={o}>{o}</TabsTab>)}
      </TabsList>
    </Tabs>
  );
}

/** The size Offstage opens with. */
const sizes: Record<string, Size> = { Full: "full", Half: "compact", Mini: "minimal" };

function Options({ state }: { state: State }) {
  const [open, setOpen] = useState(false);
  useEffect(() => {   // the app asks for this when the dock leaves a split
    const close = () => setOpen(false);
    window.addEventListener("closemenu", close);
    return () => window.removeEventListener("closemenu", close);
  }, []);
  return (
    <Menu modal={false} onOpenChange={setOpen} open={open}>
      <MenuTrigger render={<Button aria-label="Options" className="-me-1 relative z-60 rounded-lg" size="icon-xs" variant="ghost" />}><DotsIcon /></MenuTrigger>
      <MenuPopup align="end" className="menu-ease rounded-[16px] before:rounded-[15px] shadow-none [&>div]:p-2.5 compact:[&>div]:p-1.5 compact:max-w-[calc(100vw-1rem)]" halo={<Halo />}>
        <Choice label="View as" onPick={(v) => send({ type: "thumbnails", on: v === "Thumbnail" })} options={["List", "Thumbnail"]} value={state.thumbnails ? "Thumbnail" : "List"} />
        <Choice again label="Default size" onPick={(v) => { if (v === "Mini") setOpen(false); send({ type: "defaultSize", size: sizes[v] }); }} options={Object.keys(sizes)} value={Object.keys(sizes).find((k) => sizes[k] === state.defaultSize) ?? "Full"} />
        <Choice label="Offstage in screen share" short="Offstage in share" onPick={(v) => send({ type: "visible", on: v === "Visible" })} options={["Visible", "Hidden"]} value={state.visible ? "Visible" : "Hidden"} />
        <Choice label="Offstage in full screen apps" short="In full screen" onPick={(v) => send({ type: "fullScreen", on: v === "Visible" })} options={["Visible", "Hidden"]} value={state.fullScreen ? "Visible" : "Hidden"} />
        {state.displays.length > 0 && <Divider />}
        {state.displays.map((d) => (
          <MenuItem className={menuText} key={d.id} onClick={() => send({ type: "display", id: d.id })}>{d.builtIn ? <LaptopIcon className="size-4 shrink-0 compact:hidden" /> : <DisplayIcon className="size-4 shrink-0 compact:hidden" />}<span className="max-w-64 truncate compact:max-w-28 compact:whitespace-normal">Move to {d.name}</span></MenuItem>
        ))}
        <Divider />
        <p className="px-2 pt-1 text-center text-muted-foreground/60 text-sm">Offstage {version}</p>
        <MenuItem className={`${menuText} justify-center text-center text-muted-foreground/60 data-highlighted:text-muted-foreground`} onClick={() => send({ type: "author" })}>
          <span>A hobby project by <span className="text-foreground/45 underline underline-offset-3">Ajmal K P</span></span>
        </MenuItem>
      </MenuPopup>
    </Menu>
  );
}

/** Shares its row with the minimize button, which macOS draws at the start. */
function Header({ state }: { state: State }) {
  const badge = {
    setup: null,
    idle: null,
    lobby: <Badge variant="info">LOBBY</Badge>,
    call: <Options state={state} />,
    left: <Badge variant="secondary">LEFT</Badge>,
  }[state.phase];
  return (
    <header className="flex h-11 shrink-0 items-center justify-between gap-2 ps-10 pe-4 compact:gap-1 compact:ps-8 compact:pe-3">
      <h1 aria-live="polite" className="min-w-0 truncate font-semibold text-sm" title={state.title}>{state.title ?? state.code ?? "Offstage"}</h1>
      {badge}
    </header>
  );
}

/** Red on the window people see. */
/** The outline button's own hover is too faint on pure black. */
const outlineHover = "dark:hover:bg-white/12";

function Live({ className }: { className: string }) {
  return <span className={`size-3 shrink-0 text-red-500 ${className}`}><LiveIcon className="mx-0! size-3 opacity-100" /><span className="sr-only">Live</span></span>;
}

/** The pattern repeats, so the wave keeps its shape at any width. */
function WaveLine() {
  const id = useId();
  return (
    <svg aria-hidden="true" className="block h-1.5 w-0 min-w-3 flex-1 compact:min-w-0 text-muted-foreground/35" fill="none">
      <pattern height="6" id={id} patternUnits="userSpaceOnUse" width="12">
        <path d="M-3 3 q1.5 -3 3 0 t3 0 t3 0 t3 0 t3 0" stroke="currentColor" strokeWidth="0.75" transform="scale(2 1) translate(0 0)" vectorEffect="non-scaling-stroke" />
      </pattern>
      <rect fill={`url(#${id})`} height="6" width="100%" />
    </svg>
  );
}

/** A thin wavy line, with an optional text in the middle. */
/** `shimmer` goes up each time the text should light up once. */
function Wave({ className = "", text, shimmer }: { className?: string; text?: string | null; shimmer: number }) {
  const [done, setDone] = useState(shimmer);
  const line = <WaveLine />;
  return (
    <div className={`flex items-center gap-3 px-4 compact:gap-1.5 compact:px-3 ${className}`}>
      {line}
      {text && <><p className={`whitespace-nowrap text-center text-muted-foreground text-xs ${shimmer > done ? "text-shimmer" : ""}`} key={shimmer} onAnimationEnd={() => setDone(shimmer)}>{text}</p>{line}</>}
    </div>
  );
}

function Setup({ state }: { state: State }) {
  return (
    <div className="flex h-full flex-col">
      <div className="relative min-h-0 flex-1">
        <ScrollArea className="peer h-full">
          <div className="flex flex-col gap-3 px-4 pb-3 compact:px-3">
            <Step demo={<Demo className="bottom-4.5 h-[560px] origin-bottom" label="Offstage muting and unmuting a call" script={controlScript} start={controlDemo}>{(s) => <div className="flex h-full flex-col"><div className="min-h-0 flex-1"><Sources compact={false} shake={0} state={s} /></div><Controls onShare={() => {}} state={s} /></div>}</Demo>} done={state.accessibility} title="Accessibility" why="To find your call, press Meet's buttons and move windows." how={<>In <b>System & App Protection Override</b>, add Offstage and approve all access.</>} next={!state.accessibility} onOpen={() => send({ type: "grantAccessibility" })} />
            <Step warm demo={<Demo className="bottom-4.5 h-[219px] rounded-t-none origin-bottom" label="Offstage's window list, sharing one window after another" rest='[data-source="3"]' script={shareScript} start={shareDemo}>{(s) => <Sources compact={false} shake={0} state={s} />}</Demo>} done={state.screenRecording} title="Screen Recording" why="To preview your call and share windows." how={<>In <b>Screen Recording</b> settings, turn on Offstage.</>} next={state.accessibility} onOpen={() => send({ type: "grantScreen" })} />
            <p className="pt-1 text-center text-foreground/40 text-xs">Nothing recorded. Nothing tracked.</p>
          </div>
        </ScrollArea>
        <Melt edge="bottom" />
      </div>
      <Button className="my-3 self-center text-muted-foreground hover:text-foreground" onClick={() => send({ type: "showApp" })} variant="link">Show Offstage in Finder</Button>
    </div>
  );
}

/** The first open step gets the white button, the other an outline. A finished step shrinks to one plain row, without the color. */
function Step({ title, why, how, demo, done, warm, next, onOpen }: { warm?: boolean; title: string; why: string; how: ReactNode; demo: ReactNode; done: boolean; next: boolean; onOpen: () => void }) {
  // Text and button share one inset. The corner is a little tighter than concentric (21 px), which looked too round.
  const corner = "rounded-[16px] before:rounded-[15px]";
  const heading = <h2 className="font-semibold text-base">{title}</h2>;
  if (done) return (
    <Card className={corner}>
      <CardPanel className="flex items-center justify-between gap-2 p-3">{heading}<span className="font-medium text-success-foreground text-xs">READY</span></CardPanel>
    </Card>
  );
  return (
    <Card className={`${warm ? "setup-card-warm" : "setup-card"} ${corner}`} data-demo="">
      {demo}
      <CardPanel className="flex flex-col gap-3 p-3 pt-2">
        {heading}
        <p className="-mt-3 text-(--reason) text-sm">{why}</p>
        <div className="flex h-1.5 [&_svg]:text-foreground/25"><WaveLine /></div>
        <p className="text-(--how) text-xs [&_b]:font-medium [&_b]:text-(--strong)">{how}</p>
        {next ? <Button onClick={onOpen}>Open Settings</Button>
          : <Button className="border-white/25 bg-transparent text-(--strong) shadow-none before:shadow-none hover:bg-white/12 dark:bg-transparent dark:hover:bg-white/12" onClick={onOpen} variant="outline">Open Settings</Button>}
      </CardPanel>
    </Card>
  );
}

function Waiting({ state }: { state: State }) {
  const left = state.phase === "left";
  return (
    <Empty className="h-full p-4 md:p-4">
      <EmptyHeader>
        <EmptyTitle className="text-base">{left ? "You left the call" : state.phase === "lobby" ? "Ready to join" : "No active call"}</EmptyTitle>
        <EmptyDescription>{left ? "Rejoin here or in your browser." : state.blocked.length > 0 ? `Offstage has no access to ${state.blocked.join(", ")} yet.` : "Join a Meet call in any browser. Offstage finds it by itself."}</EmptyDescription>
      </EmptyHeader>
      {(left || state.blocked.length > 0) && <EmptyContent>
        {left ? <Button loading={state.pending.includes("rejoin")} onClick={() => send({ type: "rejoin" })}>Rejoin</Button>
          : <Button className={outlineHover} onClick={() => send({ type: "grantAccessibility" })} variant="outline">Allow {state.blocked[0]}</Button>}
      </EmptyContent>}
    </Empty>
  );
}

function Sources({ state, shake, compact }: { state: State; shake: number; compact: boolean }) {
  const status = (compact ? {
    off: "pick one", starting: "starting share", picker: "pick the feed", live: null, external: "sharing from Meet",
  } : {
    off: "pick one to share", starting: "starting share", picker: "choose Offstage Feed in the share picker",
    live: null, external: "sharing from Meet, pick one to switch",
  })[state.share];
  const screens: Source[] = state.screens.map((d) => ({ id: d.id, app: d.builtIn ? "Built-in display" : "Display", title: d.name, thumb: d.thumb, fallback: d.builtIn ? LaptopIcon : DisplayIcon }));
  const inUse = (s: Source) => s.id === state.selectedId || (s.id === state.liveId && state.share === "live");
  // The view is part of the key: a tile that only changes its classes does not get its border drawn.
  const group = (list: Source[]) => (
    <ShakeWrapper className="mx-2 mb-3" isInvalid={state.share === "off"} triggerShake={shake}>
      {list.length > 0 ? <div className={`grid ${state.thumbnails ? "mx-2 grid-cols-2 gap-2.5 py-px compact:mx-1 compact:grid-cols-1" : "grid-cols-1 gap-y-0.5"}`}>
        {list.map((s) => (
          <Tile faded={!inUse(s)} key={`${s.id} ${state.thumbnails}`} live={s.id === state.liveId && state.share === "live"} pending={state.pending.includes(`source:${s.id}`) || (s.id === state.selectedId && (state.share === "starting" || state.share === "picker"))} selected={s.id === state.selectedId} source={s} thumbnails={state.thumbnails} />
        ))}
      </div> : <p className="px-2 py-1 text-muted-foreground text-sm">No windows are open to share.</p>}
    </ShakeWrapper>
  );
  return (
    <section aria-label="Displays and windows to share" className="relative flex h-full flex-col pt-1.5">
      <ScrollArea className="peer min-h-0 flex-1">
        <MeetPreview name={state.browser.name} />
        <Wave className="mt-1 mb-3 h-4" shimmer={shake} text={status} />
        <Notices state={state} />
        {/* No boxes or lines. Icons and pictures line up with the preview, and only the one in use is marked: a fill in the list, a red border in the grid (white until live). */}
        {screens.length > 0 && <>{group(screens)}<Wave className="mb-3 h-4" shimmer={0} text="windows" /></>}
        {group(state.sources)}
      </ScrollArea>
      <Melt edge="top" /><Melt edge="bottom" />
    </section>
  );
}

/** Where the list goes on past its edge, it gets blurrier and darker toward it. Its styles are in index.css. */
function Melt({ edge }: { edge: "top" | "bottom" }) {
  return <div aria-hidden="true" className={`melt melt-${edge}`}><i /><i /><i /><i /><i /></div>;
}

/** Always first. It shows the call, and a click opens it; it is not a window to share. */
function MeetPreview({ name }: { name: string }) {
  const [image, setImage] = useState<string | null>(null);
  useEffect(() => {
    window.meetDockPreview = setImage;
    return () => { window.meetDockPreview = undefined; };
  }, []);
  return (
    <div className="px-4 pt-0.5 pb-2 compact:px-3">
      <Button aria-label={`Open the Meet call in ${name}`} className="h-auto w-full min-w-0 flex-col items-stretch gap-0 overflow-hidden p-0 text-start hover:border-white/32 sm:h-auto" onClick={() => send({ type: "openMeet" })} variant="outline">
        <span className="relative flex aspect-video items-center justify-center overflow-hidden bg-black">
          {image ? <img alt="" className="absolute inset-0 size-full object-contain" src={image} /> : <CameraIcon className="text-muted-foreground" />}
        </span>
      </Button>
    </div>
  );
}

/** The spinner, centered on the spot where the red dot shows. */
function Starting({ className = "" }: { className?: string }) {
  return <span className={`flex size-3 shrink-0 items-center justify-center ${className}`}><Spinner className="size-4 shrink-0" /></span>;
}
function Tile({ source, faded, live, selected, pending, thumbnails }: { source: Source; faded: boolean; live: boolean; selected: boolean; pending: boolean; thumbnails: boolean }) {
  const Icon = source.fallback ?? BrowserIcon;
  const mark = (className: string, onPicture = false) => pending ? <Starting className={`${className} ${onPicture ? "rounded-full bg-black ring-4 ring-black" : ""}`} /> : live ? <Live className={`${onPicture ? "[filter:drop-shadow(0_0_6px_#000000d9)_drop-shadow(0_1px_2px_#000000b3)]" : ""} ${className}`} /> : null;
  return (
    <Button
      aria-busy={pending}
      aria-label={`${live ? "Sharing" : "Share"} ${source.app}, ${source.title}`}
      aria-pressed={live}
      data-source={source.id}
      className={`group h-auto min-w-0 flex-col items-stretch gap-0 border-0 text-start font-normal sm:h-auto ${thumbnails
        ? `overflow-hidden rounded-md bg-black p-0 ring-1 hover:bg-black ${live ? "ring-red-500 hover:ring-red-400" : selected ? "ring-white" : "ring-white/10 hover:ring-white/40"}`
        : `rounded-lg p-2 ${live ? "bg-white/12 hover:bg-white/18" : selected ? "bg-white/6" : ""}`}`}
      onClick={() => { if (!pending) send({ type: "source", id: source.id }); }}
      title={`${source.title}, ${source.app}`}
      variant="ghost"
    >
      {thumbnails && (
        <span className="relative flex aspect-video items-center justify-center bg-white/6">
          {source.thumb ? <img alt="" className="absolute inset-0 size-full object-cover object-top" src={source.thumb} /> : <Icon className="text-muted-foreground" />}
          <span className="thumb-fade absolute inset-x-0 -bottom-px h-7" />
          {mark("absolute end-2 top-2", true)}
        </span>
      )}
      <span className={`flex min-w-0 items-center ${thumbnails ? "gap-1.5 px-2 pt-1.5 pb-2.5" : "gap-2.5"}`}>
        {source.icon ? <img alt="" className={`shrink-0 ${thumbnails ? "size-4" : "size-5"}`} src={source.icon} /> : <Icon className={`mx-0! shrink-0 text-muted-foreground ${thumbnails ? "size-4" : "size-5"}`} />}
        <span className={`min-w-0 flex-1 truncate ${thumbnails ? "font-medium text-xs" : "text-sm"} ${live ? "font-medium" : ""} ${faded ? "text-muted-foreground group-hover:text-foreground" : ""}`}>{source.title || source.app}</span>
        {!thumbnails && mark("")}
      </span>
    </Button>
  );
}

/** Icons only, in squares of 44 px, as DockSize expects. "No call" keeps its label and is 8 px higher. The buttons sit 4 px inside the window, whose corners macOS rounds by 16 px. */
const smallest = "grid gap-1 p-1 [&>button]:rounded-xl";
const bar = `${smallest} grid-flow-col auto-cols-[44px] items-center`;

/** The smallest size without a call: one button for what can be done now, or just the status. */
function Resting({ state, layout }: { state: State; layout: string }) {
  const next = state.phase === "left" ? <Control icon={<CameraIcon />} label="Rejoin" loading={state.pending.includes("rejoin")} onClick={() => send({ type: "rejoin" })} />
    : state.blocked.length > 0 ? <Control icon={<UnlockIcon />} label="Allow" onClick={() => send({ type: "grantAccessibility" })} title={`Allow ${state.blocked[0]}`} />
    : state.phase === "lobby" ? <div aria-label="Lobby" className="flex h-11 items-center justify-center text-muted-foreground" role="img"><CameraIcon className="size-4" /></div>
    : <div className="flex h-13 flex-col items-center justify-center gap-1 whitespace-nowrap pt-[3px] text-[11px] text-muted-foreground leading-4"><CameraOffIcon className="size-4" />No call</div>;
  return (
    <div className={layout}>
      {(state.notice || state.covered.length > 0) && <Control className="text-amber-400" icon={<WarningIcon />} label="Alert" onClick={() => send({ type: "peek", reason: "alert" })} />}
      {next}
    </div>
  );
}

function Controls({ state, onShare, small }: { state: State; onShare: () => void; small?: string }) {
  const sharing = state.share !== "off";
  const busy = (k: string) => state.pending.includes(k);
  return (
    <footer>
      <div className={small ?? "mx-4 mt-3 mb-4 grid grid-cols-4 gap-1 rounded-xl bg-white/8 p-1 compact:mx-3 compact:mb-3"}>
      {small && (state.notice || state.covered.length > 0) && <Control className="text-amber-400" icon={<WarningIcon />} label="Alert" onClick={() => send({ type: "peek", reason: "alert" })} />}
      {small && <Control icon={<img alt="" className="size-5" src={meetLogo} />} label="Open the Meet call" onClick={() => send({ type: "openMeet" })} />}
      <Control disabled={state.mic === "unknown"} icon={state.mic === "off" ? <MicOffIcon /> : <MicIcon />} label={state.mic === "off" ? "Unmute" : "Mute"} loading={busy("mic")} onClick={() => send({ type: "mic" })} active={state.mic === "on"} />
      <Control disabled={state.camera === "unknown"} icon={state.camera === "off" ? <CameraOffIcon /> : <CameraIcon />} label="Camera" loading={busy("camera")} onClick={() => send({ type: "camera" })} active={state.camera === "on"} pressed={state.camera === "on"} />
      <Control icon={sharing ? <StopShareIcon /> : <ShareIcon />} label={sharing ? "Stop" : "Share"} loading={busy("share")} onClick={() => { if (sharing) send({ type: "stopShare" }); else onShare(); }} active={sharing} />
      <Control icon={<LeaveIcon />} label="Leave" loading={busy("leave")} className="text-red-400 hover:bg-red-500/20" onClick={() => send({ type: "leave" })} />
      </div>
    </footer>
  );
}

/** Plain inside the strip. Only what is on gets a fill. The top padding makes up for the empty space under the label's letters. */
function Control({ icon, label, active = false, pressed, className = "", ...props }: { icon: ReactNode; label: string; active?: boolean; pressed?: boolean } & React.ComponentProps<typeof Button>) {
  return (
    <Button aria-label={label} aria-pressed={pressed} className={`h-13 w-full min-w-0 flex-col gap-1 rounded-lg border-0 px-0 pt-[3px] pb-0 text-xs compact:pt-0 minimal:pt-0 shadow-none before:hidden not-disabled:inset-shadow-none sm:h-13 sm:text-xs compact:h-9 minimal:h-11 ${active ? "text-black hover:bg-primary/80 [&_svg]:opacity-100!" : ""} ${className}`} variant={active ? "default" : "ghost"} {...props}>{icon}<span className="compact:hidden minimal:hidden">{label}</span></Button>
  );
}
