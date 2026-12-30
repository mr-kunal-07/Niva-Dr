import { useRef, useEffect, useSyncExternalStore } from "react";
const phone = matchMedia("(max-width: 770px)");
function subscribe(update: () => void) {
  phone.addEventListener("change", update);
  return () => phone.removeEventListener("change", update);
}
export function useMobile() {
  return useSyncExternalStore(subscribe, () => phone.matches);
}
export function usePhoneViewport() {
  const active = useMobile();
  useEffect(() => {
    if (!active) return;
    const vp = window.visualViewport;
    const root = document.documentElement;
    let timer = 0;
    function adjust() {
      if (vp && Math.abs(vp.scale - 1) > 0.01) return;
      root.style.setProperty(
        "--phone-height",
        (vp?.height ?? innerHeight) + "px",
      );
      root.style.setProperty("--phone-top", (vp?.offsetTop ?? 0) + "px");
      const input = document.activeElement;
      const editing =
        input instanceof HTMLElement &&
        input.matches(
          "input:not([type=checkbox]):not([type=file]),textarea,select",
        );
      root.classList.toggle(
        "phone-typing",
        editing && (!vp || innerHeight - vp.height > 90 || innerHeight < 525),
      );
      window.clearTimeout(timer);
      if (editing)
        timer = window.setTimeout(() => {
          if (input !== document.activeElement) return;
          const r = input.getBoundingClientRect();
          const dialog = input.closest("dialog");
          const top = (vp?.offsetTop ?? 0) + (dialog ? 60 : 10);
          const bottom =
            (vp?.offsetTop ?? 0) +
            (vp?.height ?? innerHeight) -
            (dialog?.querySelector(".visit-form") ? 85 : 68);
          if (r.top < top || r.bottom > bottom)
            input.scrollIntoView({ block: "center", behavior: "instant" });
        }, 120);
    }
    adjust();
    vp?.addEventListener("resize", adjust);
    vp?.addEventListener("scroll", adjust);
    window.addEventListener("resize", adjust);
    document.addEventListener("focusin", adjust);
    const afterBlur = () => queueMicrotask(adjust);
    document.addEventListener("focusout", afterBlur);
    return () => {
      clearTimeout(timer);
      vp?.removeEventListener("resize", adjust);
      vp?.removeEventListener("scroll", adjust);
      window.removeEventListener("resize", adjust);
      document.removeEventListener("focusin", adjust);
      document.removeEventListener("focusout", afterBlur);
      root.style.removeProperty("--phone-height");
      root.style.removeProperty("--phone-top");
      root.classList.remove("phone-typing");
    };
  }, [active]);
}

export function useSwipe(onLeft: () => void, onRight: () => void) {
  const touch = useRef<{ x: number; y: number; t: number } | undefined>(
    undefined,
  );
  return {
    onTouchStart: (e: React.TouchEvent) => {
      const target = e.target as HTMLElement;
      const first = e.touches[0];
      touch.current =
        phone.matches &&
        e.touches.length === 1 &&
        !target.closest("input,select,textarea,dialog,[data-scroll]")
          ? { x: first.clientX, y: first.clientY, t: Date.now() }
          : undefined;
    },
    onTouchCancel: () => {
      touch.current = undefined;
    },
    onTouchEnd: (e: React.TouchEvent) => {
      const start = touch.current;
      touch.current = undefined;
      if (
        !start ||
        e.touches.length ||
        Date.now() - start.t > 800 ||
        window.getSelection()?.toString()
      )
        return;
      const end = e.changedTouches[0];
      const dx = end.clientX - start.x;
      if (
        Math.abs(dx) >= 55 &&
        Math.abs(dx) > Math.abs(end.clientY - start.y) * 1.8
      ) {
        if (dx < 0) onLeft();
        else onRight();
      }
    },
  };
}
