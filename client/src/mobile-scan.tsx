import {
  useEffect,
  useLayoutEffect,
  useRef,
  useState,
  type ReactNode,
} from "react";
import {
  Check,
  Crop,
  Minus,
  Plus,
  RotateCcw,
  RotateCw,
  ScanLine,
  Undo2,
} from "lucide-react";
import { ErrorBox } from "./ui";
import "./mobile-scan.css";

type Size = { width: number; height: number };

// Fit the original aspect ratio, including portrait and landscape phone rotations.
// Zoom changes the viewing area only. It never changes the pixels saved.
function Viewer({
  size,
  children,
  cropping = false,
}: {
  size: Size;
  children: ReactNode;
  cropping?: boolean;
}) {
  const viewport = useRef<HTMLDivElement>(null);
  const [box, resize] = useState<Size>({ width: 0, height: 0 });
  const [zoom, setZoom] = useState(1);
  useLayoutEffect(() => {
    const observer = new ResizeObserver(([entry]) => {
      const { width, height } = entry.contentRect;
      resize({ width, height });
    });
    observer.observe(viewport.current!);
    return () => observer.disconnect();
  }, []);
  useLayoutEffect(() => {
    setZoom(1);
  }, [size.width, size.height, box.width, box.height, cropping]);
  const scale =
    Math.min(box.width / size.width, box.height / size.height) *
    (cropping ? 1 : zoom);
  const width = size.width * scale;
  const height = size.height * scale;
  useLayoutEffect(() => {
    const el = viewport.current!;
    el.scrollLeft = (el.scrollWidth - el.clientWidth) / 2;
    el.scrollTop = (el.scrollHeight - el.clientHeight) / 2;
  }, [width, height]);
  return (
    <>
      <div
        ref={viewport}
        className={"scan-viewport" + (cropping ? " cropping" : "")}
      >
        <div className="scan-frame" style={{ width, height }}>
          {children}
        </div>
      </div>
      {cropping ? (
        <small>Drag the corners to fit the page, then tap Done.</small>
      ) : (
        <div className="scan-zoom">
          <button
            className="icon"
            type="button"
            aria-label="Zoom out"
            disabled={zoom <= 1}
            onClick={() => setZoom(zoom - 0.5)}
          >
            <Minus />
          </button>
          <input
            aria-label="Preview zoom"
            type="range"
            min="1"
            max="4"
            step=".5"
            value={zoom}
            onChange={(e) => setZoom(+e.target.value)}
          />
          <button
            className="icon"
            type="button"
            aria-label="Zoom in"
            disabled={zoom >= 4}
            onClick={() => setZoom(zoom + 0.5)}
          >
            <Plus />
          </button>
          <button
            className="link"
            aria-label="Reset zoom"
            type="button"
            onClick={() => setZoom(1)}
          >
            {zoom * 100}%
          </button>
        </div>
      )}
    </>
  );
}

export function ZoomPhoto({ src, title }: { src: string; title: string }) {
  const [size, setSize] = useState<Size>({ width: 1, height: 1 });
  const [error, fail] = useState("");
  return (
    <div className="scan-review">
      <strong>{title}</strong>
      <Viewer size={size}>
        <img
          src={src}
          alt={title}
          onLoad={(e) =>
            setSize({
              width: e.currentTarget.naturalWidth,
              height: e.currentTarget.naturalHeight,
            })
          }
          onError={() =>
            fail("Preview unavailable. Check this file before saving.")
          }
        />
      </Viewer>
      <ErrorBox error={error} />
    </div>
  );
}

const page = { left: 0, top: 0, right: 1, bottom: 1 };
type Bounds = typeof page;
function Handles({
  bounds,
  set,
}: {
  bounds: Bounds;
  set: (b: Bounds) => void;
}) {
  const frame = useRef<HTMLDivElement>(null);
  return (
    <div ref={frame} className="scan-corners">
      <div
        className="scan-boundary"
        style={{
          inset: [bounds.top, 1 - bounds.right, 1 - bounds.bottom, bounds.left]
            .map((f) => f * 100 + "%")
            .join(" "),
        }}
      />
      {(["top", "bottom"] as const).flatMap((v) =>
        (["left", "right"] as const).map((h) => {
          function move(x: number, y: number) {
            const rect = frame.current!.getBoundingClientRect();
            const gapX = Math.min(1, Math.max(0.1, 44 / rect.width));
            const gapY = Math.min(1, Math.max(0.1, 44 / rect.height));
            set({
              ...bounds,
              [h]:
                h === "left"
                  ? Math.max(0, Math.min(bounds.right - gapX, x))
                  : Math.min(1, Math.max(bounds.left + gapX, x)),
              [v]:
                v === "top"
                  ? Math.max(0, Math.min(bounds.bottom - gapY, y))
                  : Math.min(1, Math.max(bounds.top + gapY, y)),
            });
          }
          return (
            <button
              type="button"
              key={v + h}
              aria-label={"Crop " + v + " " + h}
              className="scan-handle"
              style={{
                top: bounds[v] * 100 + "%",
                left: bounds[h] * 100 + "%",
              }}
              onPointerDown={(e) =>
                e.currentTarget.setPointerCapture(e.pointerId)
              }
              onPointerMove={(e) => {
                if (!e.currentTarget.hasPointerCapture(e.pointerId)) return;
                const rect = frame.current!.getBoundingClientRect();
                move(
                  (e.clientX - rect.left) / rect.width,
                  (e.clientY - rect.top) / rect.height,
                );
              }}
              onKeyDown={(e) => {
                if (!e.key.startsWith("Arrow")) return;
                e.preventDefault();
                move(
                  bounds[h] +
                    (e.key === "ArrowRight"
                      ? 0.02
                      : e.key === "ArrowLeft"
                        ? -0.02
                        : 0),
                  bounds[v] +
                    (e.key === "ArrowDown"
                      ? 0.02
                      : e.key === "ArrowUp"
                        ? -0.02
                        : 0),
                );
              }}
            />
          );
        }),
      )}
    </div>
  );
}

function paint(
  canvas: HTMLCanvasElement,
  image: HTMLImageElement,
  crop: Bounds,
  turns: number,
  enhance: boolean,
) {
  const w = turns % 2 ? image.naturalHeight : image.naturalWidth;
  const h = turns % 2 ? image.naturalWidth : image.naturalHeight;
  canvas.width = Math.max(1, Math.round(w * (crop.right - crop.left)));
  canvas.height = Math.max(1, Math.round(h * (crop.bottom - crop.top)));
  const ctx = canvas.getContext("2d");
  if (!ctx) throw Error();
  ctx.translate(
    w / 2 - Math.round(crop.left * w),
    h / 2 - Math.round(crop.top * h),
  );
  ctx.rotate((turns * Math.PI) / 2);
  ctx.drawImage(image, -image.naturalWidth / 2, -image.naturalHeight / 2);
  if (enhance) {
    // Use the same pixels for preview and export on phones without canvas filters.
    const pixels = ctx.getImageData(0, 0, canvas.width, canvas.height);
    const p = pixels.data;
    for (let i = 0; i < p.length; i += 4) {
      const luma = p[i] * 0.299 + p[i + 1] * 0.587 + p[i + 2] * 0.114;
      p[i] = p[i + 1] = p[i + 2] = (luma - 128) * 1.45 + 138;
    }
    ctx.putImageData(pixels, 0, 0);
  }
}

export function ScanReview({
  photo,
  remaining,
  retake,
  accept,
}: {
  photo: { src: string; file: File };
  remaining: number;
  retake: () => void;
  accept: (file: File) => void;
}) {
  const canvas = useRef<HTMLCanvasElement>(null);
  const [image, load] = useState<HTMLImageElement>();
  const [bounds, setBounds] = useState(page);
  const [editing, edit] = useState<Bounds>();
  const [turns, rotate] = useState(0);
  const [enhance, contrast] = useState(false);
  const [size, setSize] = useState<Size>();
  const [saving, save] = useState(false);
  const [error, fail] = useState("");
  const preview = editing ? page : bounds;
  useEffect(() => {
    const el = new Image();
    el.onload = () => load(el);
    el.onerror = () => fail("Unable to read this photo. Please retake it.");
    el.src = photo.src;
    return () => {
      el.onload = el.onerror = null;
    };
  }, [photo.src]);
  useLayoutEffect(() => {
    if (!image || !canvas.current) return;
    try {
      paint(canvas.current, image, preview, turns, enhance);
      setSize({ width: canvas.current.width, height: canvas.current.height });
      fail("");
    } catch {
      setSize(undefined);
      fail("Cannot prepare this photo. Reset it or retake the page.");
    }
  }, [image, preview, turns, enhance]);
  function turn() {
    rotate((turns + 1) % 4);
    setBounds({
      left: 1 - bounds.bottom,
      top: bounds.left,
      right: 1 - bounds.top,
      bottom: bounds.right,
    });
  }
  const changed =
    turns !== 0 ||
    enhance ||
    Object.keys(page).some(
      (k) => page[k as keyof Bounds] !== bounds[k as keyof Bounds],
    );
  async function usePhoto() {
    if (!changed) return accept(photo.file);
    const c = canvas.current;
    if (!c || !size || saving) return;
    save(true);
    try {
      for (const quality of [0.94, 0.88, 0.82]) {
        const blob = await new Promise<Blob | null>((done) =>
          c.toBlob(done, "image/jpeg", quality),
        );
        if (!c.isConnected) return;
        if (!blob || blob.type !== "image/jpeg") throw Error();
        if (blob.size <= remaining)
          return accept(
            new File([blob], photo.file.name, { type: "image/jpeg" }),
          );
      }
      fail("This scan is too large. Crop it further or use Original.");
    } catch {
      fail("Cannot save this scan. Try Original or retake the page.");
    } finally {
      save(false);
    }
  }
  return (
    <div className="scan-review">
      <Viewer size={size ?? { width: 1, height: 1 }} cropping={!!editing}>
        <canvas ref={canvas} aria-label="Report photo preview" role="img" />
        {editing && <Handles bounds={editing} set={edit} />}
      </Viewer>
      <ErrorBox error={error} />
      {editing ? (
        <div className="scan-actions">
          <button
            className="secondary"
            type="button"
            onClick={() => edit(undefined)}
          >
            Cancel crop
          </button>
          <button
            className="primary"
            type="button"
            onClick={() => {
              setBounds(editing);
              edit(undefined);
            }}
          >
            <Check />
            Done
          </button>
        </div>
      ) : (
        <>
          <div className="scan-tools">
            <button
              disabled={!size || saving}
              type="button"
              onClick={() => edit(bounds)}
            >
              <Crop />
              Crop
            </button>
            <button disabled={!size || saving} type="button" onClick={turn}>
              <RotateCw />
              Rotate
            </button>
            <button
              disabled={!size || saving}
              type="button"
              aria-pressed={enhance}
              onClick={() => contrast(!enhance)}
            >
              <ScanLine />
              Enhance
            </button>
            <button
              disabled={!changed || saving}
              type="button"
              onClick={() => {
                setBounds(page);
                rotate(0);
                contrast(false);
              }}
            >
              <Undo2 />
              Original
            </button>
          </div>
          <small>Check that all text is readable before using the photo.</small>
          <div className="scan-actions">
            <button
              disabled={saving}
              className="secondary"
              type="button"
              onClick={retake}
            >
              <RotateCcw />
              Retake
            </button>
            <button
              disabled={!size || saving}
              className="primary"
              type="button"
              onClick={usePhoto}
            >
              <Check />
              {saving ? "Preparing…" : "Use photo"}
            </button>
          </div>
        </>
      )}
    </div>
  );
}
