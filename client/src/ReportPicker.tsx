import { useState, useEffect, useRef } from "react";
import { createPortal } from "react-dom";
import {
  Camera,
  Upload,
  Trash2,
  FileText,
  RotateCcw,
  Check,
} from "lucide-react";
import { Modal, ErrorBox } from "./ui";
import { useMobile } from "./mobile";
import { ScanReview, ZoomPhoto } from "./mobile-scan";

export type Report = {
  file: File;
  name: string;
  defaultName?: string;
  extension: string;
  id: number;
};
const maxSize = 5 * 1024 * 1024;
const maxCount = 3;
export function filename(r: Report) {
  const base = r.name.trim() || r.defaultName || "";
  return base.toLowerCase().endsWith(r.extension.toLowerCase())
    ? base
    : base + r.extension;
}
export function invalidReports(reports: Report[]) {
  const names = new Set<string>();
  for (const r of reports) {
    if (
      (!r.name.trim() && !r.defaultName) ||
      filename(r).toLowerCase() === r.extension.toLowerCase() ||
      /[\\/:*?"<>|\p{Cc}\p{Cf}]/u.test(filename(r))
    )
      return "Enter a report name without special filename characters.";
    const key = filename(r).toLowerCase();
    if (names.has(key)) return "Give each report a different name.";
    names.add(key);
  }
  return "";
}

function ReportCamera({
  close,
  use,
  remaining,
}: {
  close: () => void;
  use: (file: File) => void;
  remaining: number;
}) {
  const video = useRef<HTMLVideoElement>(null);
  const [ready, setReady] = useState(false);
  const mobile = useMobile();
  const [photo, setPhoto] = useState<{
    src: string;
    file: File;
    scan: boolean;
  }>();
  const [error, fail] = useState("");
  const [attempt, retry] = useState(0);
  const [processing, work] = useState(false);
  const unavailable =
    "Camera unavailable. Allow camera access on HTTPS or localhost, or upload a photo from your device.";
  useEffect(() => {
    if (photo) return;
    const player = video.current!;
    let disposed = false;
    let stream: MediaStream | undefined;
    const stop = () => {
      stream?.getTracks().forEach((t) => t.stop());
      player.srcObject = null;
    };
    const leave = () => {
      if (document.hidden) {
        disposed = true;
        stop();
        setReady(false);
        fail("Camera paused while the page was hidden. Reopen it to continue.");
      }
    };
    document.addEventListener("visibilitychange", leave);
    async function start() {
      try {
        stream = await navigator.mediaDevices.getUserMedia({
          video: {
            facingMode: { ideal: "environment" },
            width: { ideal: 2560 },
            height: { ideal: 1920 },
          },
          audio: false,
        });
        if (disposed) {
          stop();
          return;
        }
        stream.getVideoTracks()[0].onended = () => {
          if (!disposed) {
            fail(unavailable);
            setReady(false);
            stop();
          }
        };
        player.srcObject = stream;
        await player.play();
      } catch {
        if (!disposed) {
          fail(unavailable);
          stop();
        }
      }
    }
    void start();
    return () => {
      disposed = true;
      stop();
      document.removeEventListener("visibilitychange", leave);
    };
  }, [photo, attempt]);
  async function capture() {
    const v = video.current;
    if (!v || !v.videoWidth || !v.videoHeight || processing) return;
    work(true);
    try {
      const canvas = document.createElement("canvas");
      const scale = Math.min(1, 2560 / Math.max(v.videoWidth, v.videoHeight));
      canvas.width = Math.round(v.videoWidth * scale);
      canvas.height = Math.round(v.videoHeight * scale);
      const ctx = canvas.getContext("2d");
      if (!ctx) throw Error();
      ctx.drawImage(v, 0, 0, canvas.width, canvas.height);
      // Show the same JPEG that will be saved. Avoid degrading text to fit a full visit.
      for (const quality of [0.94, 0.88, 0.82]) {
        const blob = await new Promise<Blob | null>((resolve) =>
          canvas.toBlob(resolve, "image/jpeg", quality),
        );
        if (!blob || blob.type !== "image/jpeg") throw Error();
        if (blob.size > remaining) continue;
        const src = await readPreview(blob);
        fail("");
        setPhoto({
          src,
          scan: mobile,
          file: new File([blob], "Report photo.jpg", { type: "image/jpeg" }),
        });
        return;
      }
      fail(
        "This photo exceeds the remaining 5 MB visit allowance. Remove a file or upload a smaller photo.",
      );
    } catch {
      fail("Unable to capture this photo. Try again or upload a file.");
    } finally {
      work(false);
    }
  }
  function restart() {
    setReady(false);
    fail("");
    setPhoto(undefined);
    retry((n) => n + 1);
  }
  return (
    <Modal title="Report camera" close={close} fullScreen>
      {photo?.scan ? (
        <ScanReview
          photo={photo}
          remaining={remaining}
          retake={restart}
          accept={use}
        />
      ) : (
        <div className="stack report-camera">
          {photo ? (
            <>
              <img alt="Report photo preview" src={photo.src} />
              <small>
                Check that all text is readable before using the photo.
              </small>
            </>
          ) : (
            <>
              <video
                ref={video}
                aria-label="Live report camera"
                playsInline
                muted
                autoPlay
                hidden={!!error && !ready}
                onPlaying={() => setReady(true)}
              />
              {!error && (
                <small role="status">
                  {ready
                    ? "Fit the whole page in the frame and hold steady."
                    : "Opening camera…"}
                </small>
              )}
            </>
          )}
          <ErrorBox error={error} />
          <div className="actions end">
            <button type="button" className="secondary" onClick={close}>
              Cancel
            </button>
            {photo ? (
              <>
                <button type="button" className="secondary" onClick={restart}>
                  <RotateCcw />
                  Retake
                </button>
                <button
                  type="button"
                  className="primary"
                  onClick={() => use(photo.file)}
                >
                  <Check />
                  Use photo
                </button>
              </>
            ) : error && !ready ? (
              <button type="button" className="secondary" onClick={restart}>
                Retry camera
              </button>
            ) : (
              <button
                type="button"
                className="primary"
                disabled={!ready || processing}
                onClick={capture}
              >
                <Camera />
                Capture photo
              </button>
            )}
          </div>
        </div>
      )}
    </Modal>
  );
}
function readPreview(blob: Blob) {
  return new Promise<string>((resolve, reject) => {
    const reader = new FileReader();
    reader.onload = () => resolve(String(reader.result));
    reader.onerror = () => reject(reader.error);
    reader.readAsDataURL(blob);
  });
}
function Thumb({
  file,
  preview,
}: {
  file: File;
  preview?: { title: string; open: (src: string) => void };
}) {
  const [src, show] = useState("");
  useEffect(() => {
    let current = true;
    if (file.type === "image/jpeg" || file.type === "image/png")
      readPreview(file)
        .then((data) => {
          if (current) show(data);
        })
        .catch(() => {});
    return () => {
      current = false;
    };
  }, [file]);
  if (!src) return <FileText />;
  return preview ? (
    <button
      className="scan-thumb"
      type="button"
      aria-label={"Preview " + preview.title}
      onClick={() => preview.open(src)}
    >
      <img alt="" src={src} />
    </button>
  ) : (
    <img alt="" src={src} />
  );
}
export function ReportPicker({
  files,
  attach,
}: {
  files: Report[];
  attach: (items: Report[]) => void;
}) {
  const [camera, open] = useState(false);
  const mobile = useMobile();
  const [preview, show] = useState<{ title: string; src: string }>();
  const [error, fail] = useState("");
  const serial = useRef(0);
  const remaining = maxSize - files.reduce((n, r) => n + r.file.size, 0);
  const full = files.length === maxCount || remaining <= 0;
  function add(items: File[]) {
    if (!items.length) return;
    if (
      files.length + items.length > maxCount ||
      items.reduce((n, f) => n + f.size, 0) > remaining
    ) {
      fail("Choose up to 3 reports per save, 5 MB combined.");
      return;
    }
    const next = files.slice();
    for (const file of items) {
      const ext = file.name.match(/\.(pdf|jpe?g|png)$/i)?.[0];
      if (!ext || !file.size) {
        fail("Choose a non-empty PDF, JPG or PNG.");
        return;
      }
      const base =
        file.name.slice(0, -ext.length).trim().slice(0, 145) || "Report";
      const r: Report = {
        file,
        name: base,
        extension: ext,
        id: ++serial.current,
      };
      let i = 2;
      while (
        next.some(
          (item) => filename(item).toLowerCase() === filename(r).toLowerCase(),
        )
      )
        r.name = base + " " + i++;
      if (mobile) r.defaultName = r.name;
      next.push(r);
    }
    fail("");
    attach(next);
  }
  return (
    <div className="reports">
      <div className="actions">
        <button
          className="secondary"
          type="button"
          disabled={full}
          onClick={() => {
            fail("");
            open(true);
          }}
        >
          <Camera />
          Take report photo
        </button>
        <label className="secondary file-picker">
          <Upload />
          Upload files
          <input
            type="file"
            multiple
            disabled={full}
            aria-label="Attach reports"
            accept=".pdf,.jpg,.jpeg,.png"
            onChange={(e) => {
              add(Array.from(e.target.files ?? []));
              e.target.value = "";
            }}
          />
        </label>
      </div>
      <small role={mobile ? "status" : undefined}>
        PDF, JPG, PNG · {files.length} of 3 files · 5 MB total
        {mobile && files.length > 0 && (
          <span className="scan-capacity">
            {full
              ? "Limit reached"
              : remaining < 10486
                ? "Less than 0.01 MB left"
                : (remaining / 1048576).toFixed(2) + " MB left"}{" "}
            · Names are optional
          </span>
        )}
      </small>
      <ErrorBox error={error} />
      {files.map((r, i) => (
        <div key={r.id} className="report-entry">
          <Thumb
            file={r.file}
            preview={
              mobile
                ? {
                    title: filename(r),
                    open: (src) => show({ src, title: filename(r) }),
                  }
                : undefined
            }
          />
          <label>
            Report name {i + 1}
            <input
              type="text"
              required={!mobile}
              maxLength={150}
              value={mobile ? r.name : r.name || r.defaultName || ""}
              placeholder={
                mobile ? r.defaultName || r.name : "e.g. Blood count"
              }
              onChange={(e) => {
                fail("");
                attach(
                  files.map((item) =>
                    item === r
                      ? {
                          ...r,
                          name: e.target.value,
                          defaultName: mobile
                            ? r.defaultName || r.name
                            : undefined,
                        }
                      : item,
                  ),
                );
              }}
            />
          </label>
          <small>{r.extension}</small>
          <button
            className="icon danger"
            type="button"
            title="Remove report"
            aria-label={"Remove report " + (i + 1)}
            onClick={() => {
              fail("");
              attach(files.filter((f) => f !== r));
            }}
          >
            <Trash2 />
          </button>
        </div>
      ))}
      {files.length > 0 && (
        <small>
          Reports and names are saved with the visit and excluded from drafts.
        </small>
      )}
      {preview &&
        createPortal(
          <Modal
            title="Report preview"
            close={() => show(undefined)}
            fullScreen
          >
            <ZoomPhoto {...preview} />
          </Modal>,
          document.body,
        )}
      {camera &&
        createPortal(
          <ReportCamera
            remaining={remaining}
            close={() => open(false)}
            use={(file) => {
              add([file]);
              open(false);
            }}
          />,
          document.body,
        )}
    </div>
  );
}
