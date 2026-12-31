import { type ReactNode, useEffect, useRef, useState } from "react";

/**
 * The merchant portal's ShakeWrapper, rebuilt for the dock without its red border.
 * Shakes its children when `triggerShake` goes up while `isInvalid` is true.
 */
export function ShakeWrapper({ children, triggerShake, isInvalid, className = "" }: { children: ReactNode; triggerShake: number; isInvalid: boolean; className?: string }) {
  const [shake, setShake] = useState("");
  const last = useRef(triggerShake);
  useEffect(() => {
    // Another name each time, so the animation runs again.
    if (triggerShake > last.current && isInvalid) setShake((s) => (s === "shake" ? "shake-alt" : "shake"));
    last.current = triggerShake;
  }, [triggerShake, isInvalid]);
  return <div className={`${className} ${shake}`}>{children}</div>;
}
