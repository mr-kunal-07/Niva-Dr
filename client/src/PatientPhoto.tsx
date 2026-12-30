import { useRef, useState } from "react";
import { Camera, Trash2, Upload, UserRound } from "lucide-react";
import { initials, type Patient } from "./api";

type PhotoInfo = Pick<Patient, "id"> &
  Partial<Pick<Patient, "hasPhoto" | "updatedAt">>;

export function photoUrl(patient?: PhotoInfo) {
  return patient?.hasPhoto
    ? "/api/patients/" +
        patient.id +
        "/photo?v=" +
        encodeURIComponent(patient.updatedAt || "")
    : "";
}

export function PatientAvatar({
  name,
  number,
  large,
  ...patient
}: PhotoInfo & Pick<Patient, "name" | "number"> & { large?: boolean }) {
  const src = photoUrl(patient);
  const [failed, setFailed] = useState("");
  return (
    <span className={"avatar tone" + (number % 4) + (large ? " large" : "")}>
      {src && src !== failed ? (
        <img
          src={src}
          alt=""
          loading={large ? "eager" : "lazy"}
          onError={() => setFailed(src)}
        />
      ) : (
        initials(name)
      )}
    </span>
  );
}

// Only send a small re-encoded portrait. The original stays on the device.
export async function preparePhoto(file: File) {
  if (!["image/jpeg", "image/png", "image/webp"].includes(file.type))
    throw new Error("Choose a JPG, PNG or WebP patient photo.");
  if (file.size > 10 * 1024 * 1024)
    throw new Error("Choose a patient photo up to 10 MB.");
  const bitmap = await createImageBitmap(file).catch(() => {
    throw new Error("Could not read this photo. Choose a different image.");
  });
  try {
    const scale = Math.min(1, 512 / Math.max(bitmap.width, bitmap.height));
    const canvas = document.createElement("canvas");
    canvas.width = Math.max(1, Math.round(bitmap.width * scale));
    canvas.height = Math.max(1, Math.round(bitmap.height * scale));
    const ctx = canvas.getContext("2d");
    if (!ctx) throw new Error("Could not prepare the photo on this device.");
    ctx.fillStyle = "#fff";
    ctx.fillRect(0, 0, canvas.width, canvas.height);
    ctx.drawImage(bitmap, 0, 0, canvas.width, canvas.height);
    const photo = canvas.toDataURL("image/jpeg", 0.9);
    if (!photo.startsWith("data:image/jpeg;base64,"))
      throw new Error("Could not prepare the photo on this device.");
    return photo;
  } finally {
    bitmap.close();
  }
}

export function PatientPhotoField({
  preview,
  busy,
  choose,
  remove,
}: {
  preview: string;
  busy: boolean;
  choose: (file: File) => void;
  remove: () => void;
}) {
  const picker = useRef<HTMLInputElement>(null);
  return (
    <div className="photo-field">
      <div className="photo-preview">
        {preview ? (
          <img src={preview} alt="Patient photo preview" />
        ) : (
          <UserRound aria-hidden="true" />
        )}
      </div>
      <div className="photo-options">
        <strong>Patient photo</strong>
        <div className="actions">
          <input
            type="file"
            name="photo"
            ref={picker}
            hidden
            aria-label="Choose patient photo"
            accept="image/jpeg,image/png,image/webp"
            disabled={busy}
            onChange={(event) => {
              const file = event.currentTarget.files?.[0];
              event.currentTarget.value = "";
              if (file) choose(file);
            }}
          />
          <button
            type="button"
            className="secondary"
            disabled={busy}
            onClick={() => picker.current?.click()}
          >
            {preview ? <Upload /> : <Camera />}
            {preview ? "Replace photo" : "Upload photo"}
          </button>
          {preview && (
            <button
              type="button"
              className="icon danger"
              title="Remove photo"
              aria-label="Remove photo"
              disabled={busy}
              onClick={remove}
            >
              <Trash2 />
            </button>
          )}
        </div>
        <small>JPG, PNG or WebP · Up to 10 MB</small>
      </div>
    </div>
  );
}
