import { useEffect, useRef, useState, type PointerEvent } from "react";
import {
  ChevronLeft,
  ChevronRight,
  Download,
  Files,
  FileText,
  FileImage,
  LayoutGrid,
  List,
  ZoomIn,
  ZoomOut,
} from "lucide-react";
import type {
  PDFDocumentLoadingTask,
  PDFDocumentProxy,
  PDFPageProxy,
  RenderTask,
} from "pdfjs-dist";
import worker from "pdfjs-dist/build/pdf.worker.min.mjs?url";
import { date, type Patient, type Visit } from "./api";
import { Empty, Modal } from "./ui";
import { downloadFile } from "./Prescription";
import "./mobile-gallery.css";

type Report = Visit["attachments"][number] & { day: string; path: string };
const isPDF = (f: Report) => /\.pdf$/i.test(f.name);

export function ReportGallery({ p, visits }: { p: Patient; visits: Visit[] }) {
  const files = visits.flatMap((v) =>
    v.attachments.map((f) => ({
      ...f,
      day: v.visitedOn,
      path:
        "/api/patients/" + p.id + "/visits/" + v.id + "/attachments/" + f.id,
    })),
  );
  const [grid, setGrid] = useState(false);
  const [selected, select] = useState("");
  const index = files.findIndex((f) => f.path === selected);
  const file = files[index];
  const [attempt, retry] = useState(0);
  return (
    <section className="card padded phone-reports">
      <div className="between report-heading">
        <h2>Reports · {files.length}</h2>
        {files.length > 0 && (
          <div className="switch" role="group" aria-label="Report layout">
            <button
              type="button"
              aria-label="List view"
              aria-pressed={!grid}
              onClick={() => setGrid(false)}
            >
              <List />
            </button>
            <button
              type="button"
              aria-label="Grid view"
              aria-pressed={grid}
              onClick={() => setGrid(true)}
            >
              <LayoutGrid />
            </button>
          </div>
        )}
      </div>
      {!files.length ? (
        <Empty
          icon={Files}
          title="No saved reports"
          text="Capture a page or upload files when recording a visit."
        />
      ) : (
        <div className={grid ? "report-grid" : "report-list"}>
          {files.map((f) => (
            <button
              type="button"
              key={f.path}
              className={grid ? "report-card" : "line-item"}
              onClick={() => select(f.path)}
            >
              {grid && !isPDF(f) ? (
                <Thumbnail path={f.path} />
              ) : (
                <span className={isPDF(f) ? "file-pdf" : "file-image"}>
                  {isPDF(f) ? <FileText /> : <FileImage />}
                </span>
              )}
              <span>
                <strong title={f.name}>{f.name}</strong>
                <small>
                  {date(f.day)} · {f.name.split(".").pop()?.toUpperCase()}
                </small>
              </span>
              {!grid && <ChevronRight />}
            </button>
          ))}
        </div>
      )}
      {file && (
        <Modal
          title={"Report " + (index + 1) + " of " + files.length}
          fullScreen
          close={() => select("")}
        >
          <div className="report-screen">
            <div className="file-heading">
              <button
                type="button"
                aria-label="Previous report"
                disabled={!index}
                onClick={() => select(files[index - 1].path)}
              >
                <ChevronLeft />
              </button>
              <div aria-live="polite">
                <strong title={file.name}>{file.name}</strong>
                <small>{date(file.day)}</small>
              </div>
              <button
                type="button"
                aria-label="Next report"
                disabled={index === files.length - 1}
                onClick={() => select(files[index + 1].path)}
              >
                <ChevronRight />
              </button>
            </div>
            <Preview
              key={selected + attempt}
              file={file}
              retry={() => retry((x) => x + 1)}
            />
          </div>
        </Modal>
      )}
    </section>
  );
}

async function fetchReport(path: string, signal: AbortSignal) {
  const result = await fetch(path, {
    headers: { "X-Niva": "1" },
    cache: "no-store",
    signal,
  });
  if (result.status === 401 && !signal.aborted)
    window.dispatchEvent(new Event("expired"));
  if (!result.ok) throw new Error();
  return result.blob();
}

// At most two images can be fetched and decoded at once. Leaving the viewport
// cancels the pending request and releases the thumbnail's pixel buffer.
const queues = [Promise.resolve(), Promise.resolve()];
let nextQueue = 0;
function Thumbnail({ path }: { path: string }) {
  const target = useRef<HTMLSpanElement>(null);
  const canvas = useRef<HTMLCanvasElement>(null);
  const [status, set] = useState<"loading" | "ready" | "failed">("loading");
  useEffect(() => {
    const node = canvas.current!;
    let controller: AbortController | undefined;
    function release() {
      controller?.abort();
      controller = undefined;
      node.width = node.height = 0;
    }
    async function paint(signal: AbortSignal) {
      if (signal.aborted) return;
      const blob = await fetchReport(path, signal);
      if (signal.aborted) return;
      const image = await createImageBitmap(blob);
      try {
        if (signal.aborted) return;
        const ratio = Math.min(1, 360 / Math.max(image.width, image.height));
        node.width = Math.max(1, Math.round(image.width * ratio));
        node.height = Math.max(1, Math.round(image.height * ratio));
        const ctx = node.getContext("2d");
        if (!ctx) throw new Error();
        ctx.drawImage(image, 0, 0, node.width, node.height);
        set("ready");
      } finally {
        image.close();
      }
    }
    if (typeof IntersectionObserver === "undefined") {
      set("failed");
      return;
    }
    const observer = new IntersectionObserver((entries) => {
      if (!entries[entries.length - 1].isIntersecting) {
        release();
        set("loading");
        return;
      }
      if (controller) return;
      controller = new AbortController();
      const { signal } = controller;
      const slot = nextQueue++ % queues.length;
      queues[slot] = queues[slot]
        .then(() => paint(signal))
        .catch(() => {
          if (!signal.aborted) set("failed");
        });
    });
    observer.observe(target.current!);
    return () => {
      observer.disconnect();
      release();
    };
  }, [path]);
  return (
    <span className="file-image" ref={target}>
      <canvas ref={canvas} width="0" height="0" hidden={status !== "ready"} />
      {status !== "ready" && <FileImage />}
      {status === "failed" && <small>No preview</small>}
    </span>
  );
}

// Keep one original, and render only the active page. Never embed uploaded files
// as documents or expose report URLs to a third-party preview service.
function Preview({ file, retry }: { file: Report; retry: () => void }) {
  const [source, setSource] = useState<Blob>();
  const [doc, setDoc] = useState<PDFDocumentProxy>();
  const [page, go] = useState(1);
  const [error, fail] = useState("");
  useEffect(() => {
    const controller = new AbortController();
    const { signal } = controller;
    let task: PDFDocumentLoadingTask | undefined;
    async function load() {
      const blob = await fetchReport(file.path, signal);
      if (signal.aborted) return;
      setSource(blob);
      if (!isPDF(file)) return;
      const [pdfjs, data] = await Promise.all([
        import("pdfjs-dist"),
        blob.arrayBuffer(),
      ]);
      if (signal.aborted) return;
      pdfjs.GlobalWorkerOptions.workerSrc = worker;
      task = pdfjs.getDocument({
        data,
        useWasm: false,
        useWorkerFetch: false,
        stopAtErrors: true,
        canvasMaxAreaInBytes: 16_000_000,
        maxImageSize: 16_000_000,
      });
      const pdf = await task.promise;
      if (!signal.aborted) setDoc(pdf);
    }
    load().catch((e) => {
      if (!signal.aborted)
        fail(
          e?.name === "PasswordException"
            ? "This PDF is password protected. Download it to open it."
            : "Could not open this report.",
        );
    });
    return () => {
      controller.abort();
      void task?.destroy().catch(() => {});
    };
  }, [file.path]);
  const [zoom, setZoom] = useState(1);
  const ready = source && (!isPDF(file) || doc);
  const change = (n: number) => {
    go(n);
    setZoom(1);
  };
  return (
    <>
      {error ? (
        <div className="report-message">
          <p role="alert">{error}</p>
          <button type="button" className="secondary" onClick={retry}>
            Try again
          </button>
        </div>
      ) : ready ? (
        <ReportPage
          key={page}
          doc={doc}
          source={source}
          page={page}
          name={file.name}
          zoom={zoom}
          setZoom={setZoom}
          fail={fail}
        />
      ) : (
        <div className="report-message" role="status">
          Opening report…
        </div>
      )}
      <div className="file-controls">
        {doc && doc.numPages > 1 && (
          <div className="file-pages">
            <button
              type="button"
              aria-label="Previous page"
              disabled={page === 1 || !!error}
              onClick={() => change(page - 1)}
            >
              <ChevronLeft />
            </button>
            <span aria-live="polite">
              Page {page} of {doc.numPages}
            </span>
            <button
              type="button"
              aria-label="Next page"
              disabled={page === doc.numPages || !!error}
              onClick={() => change(page + 1)}
            >
              <ChevronRight />
            </button>
          </div>
        )}
        <div className="file-tools">
          <button
            type="button"
            aria-label="Zoom out"
            disabled={zoom <= 1 || !!error}
            onClick={() => setZoom(Math.max(1, zoom - 0.5))}
          >
            <ZoomOut />
          </button>
          <button
            type="button"
            aria-label="Fit to screen"
            disabled={!ready || !!error}
            onClick={() => setZoom(1)}
          >
            {Math.round(zoom * 100)}%
          </button>
          <button
            type="button"
            aria-label="Zoom in"
            disabled={!ready || zoom >= 4 || !!error}
            onClick={() => setZoom(Math.min(4, zoom + 0.5))}
          >
            <ZoomIn />
          </button>
          <button
            type="button"
            className="link"
            disabled={!source}
            onClick={() => {
              if (source) downloadFile(source, file.name);
            }}
          >
            <Download />
            Download
          </button>
        </div>
      </div>
    </>
  );
}

const center = { x: 0, y: 0 };
type Point = typeof center;
const distance = (a: Point, b: Point) => Math.hypot(a.x - b.x, a.y - b.y);
const middle = (a: Point, b: Point) => ({
  x: (a.x + b.x) / 2,
  y: (a.y + b.y) / 2,
});
function ReportPage({
  source,
  page,
  doc,
  name,
  zoom,
  setZoom,
  fail,
}: {
  source: Blob;
  page: number;
  doc?: PDFDocumentProxy;
  name: string;
  zoom: number;
  setZoom: (v: number) => void;
  fail: (message: string) => void;
}) {
  const canvas = useRef<HTMLCanvasElement>(null);
  const [loading, wait] = useState(true);
  const [offset, move] = useState(center);
  const pointers = useRef(new Map<number, Point>());
  useEffect(() => {
    const node = canvas.current!;
    let cancelled = false,
      render: RenderTask | undefined,
      pdfPage: PDFPageProxy | undefined;
    // Cap the active canvas while retaining enough resolution for zoom.
    const scale = (w: number, h: number) =>
      Math.min(3600 / Math.max(w, h), Math.sqrt(3_600_000 / (w * h)));
    async function paint() {
      if (doc) {
        const pdf = await doc.getPage(page);
        if (cancelled) {
          pdf.cleanup();
          return;
        }
        pdfPage = pdf;
        const natural = pdf.getViewport({ scale: 1 });
        const viewport = pdf.getViewport({
          scale: scale(natural.width, natural.height),
        });
        node.width = Math.max(1, Math.ceil(viewport.width));
        node.height = Math.max(1, Math.ceil(viewport.height));
        render = pdf.render({ canvas: node, viewport });
        await render.promise;
      } else {
        const image = await createImageBitmap(source);
        try {
          if (cancelled) return;
          const ratio = Math.min(1, scale(image.width, image.height));
          node.width = Math.max(1, Math.round(image.width * ratio));
          node.height = Math.max(1, Math.round(image.height * ratio));
          const ctx = node.getContext("2d");
          if (!ctx) throw new Error();
          ctx.fillStyle = "#fff";
          ctx.fillRect(0, 0, node.width, node.height);
          ctx.drawImage(image, 0, 0, node.width, node.height);
        } finally {
          image.close();
        }
      }
      if (!cancelled) wait(false);
    }
    paint().catch(() => {
      if (!cancelled)
        fail(
          "Could not preview this report. Download the original to view it.",
        );
    });
    return () => {
      cancelled = true;
      render?.cancel();
      pdfPage?.cleanup();
      node.width = node.height = 0;
    };
  }, [source, doc, page, fail]);
  // Constrain panning to the fitted canvas. Re-center on a viewport resize.
  const [bounds, measure] = useState(center);
  useEffect(() => {
    const surface = canvas.current!.parentElement!;
    const observer = new ResizeObserver(() => {
      measure({ x: surface.clientWidth, y: surface.clientHeight });
      move(center);
      pointers.current.clear();
    });
    observer.observe(surface);
    return () => observer.disconnect();
  }, []);
  const size = canvas.current;
  const fit = size
    ? Math.min(bounds.x / size.width, bounds.y / size.height)
    : 0;
  function clamp(point: Point, k: number) {
    const limit = (value: number, range: number) =>
      Math.sign(value) * Math.min(Math.abs(value), Math.max(0, range / 2));
    return {
      x: limit(point.x, (size?.width || 0) * fit * k - bounds.x),
      y: limit(point.y, (size?.height || 0) * fit * k - bounds.y),
    };
  }
  const position = clamp(offset, zoom);
  // Two pointers can move in one frame before React commits either change.
  const gesture = useRef({ position, zoom });
  function pan(e: PointerEvent<HTMLDivElement>) {
    const { position, zoom } = gesture.current;
    const points = pointers.current,
      prev = points.get(e.pointerId);
    if (!prev) return;
    const current = { x: e.clientX, y: e.clientY };
    points.set(e.pointerId, current);
    const other = Array.from(points.entries()).find(
      ([id]) => id !== e.pointerId,
    )?.[1];
    if (!other) {
      const next = clamp(
        {
          x: position.x + current.x - prev.x,
          y: position.y + current.y - prev.y,
        },
        zoom,
      );
      gesture.current.position = next;
      move(next);
      return;
    }
    const start = middle(prev, other),
      end = middle(current, other),
      rect = e.currentTarget.getBoundingClientRect();
    const k = Math.min(
      4,
      Math.max(
        1,
        (zoom * distance(current, other)) / Math.max(1, distance(prev, other)),
      ),
    );
    const x = start.x - rect.left - rect.width / 2,
      y = start.y - rect.top - rect.height / 2;
    const next = clamp(
      {
        x: end.x - start.x + x + ((position.x - x) * k) / zoom,
        y: end.y - start.y + y + ((position.y - y) * k) / zoom,
      },
      k,
    );
    gesture.current = { position: next, zoom: k };
    move(next);
    setZoom(k);
  }
  useEffect(() => {
    if (zoom === 1) move(center);
  }, [zoom]);
  return (
    <div
      className="report-stage"
      onPointerDown={(e) => {
        if (!loading && pointers.current.size < 2) {
          if (!pointers.current.size) gesture.current = { position, zoom };
          e.currentTarget.setPointerCapture(e.pointerId);
          pointers.current.set(e.pointerId, { x: e.clientX, y: e.clientY });
        }
      }}
      onPointerMove={pan}
      onLostPointerCapture={(e) => pointers.current.delete(e.pointerId)}
      onDoubleClick={() => {
        move(center);
        setZoom(zoom > 1 ? 1 : 2);
      }}
    >
      {loading && <span role="status">Rendering report…</span>}
      <canvas
        ref={canvas}
        role="img"
        aria-label={name + " · Page " + page}
        style={{
          visibility: loading ? "hidden" : "visible",
          transform:
            "translate(" +
            position.x +
            "px," +
            position.y +
            "px) scale(" +
            zoom +
            ")",
        }}
      />
    </div>
  );
}
