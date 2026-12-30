import { InstallApp, InstallAPK } from "./InstallApp";
import { useRef, useState, type FormEvent, type ChangeEvent } from "react";
import {
  Building2,
  Check,
  ImagePlus,
  LogOut,
  ShieldCheck,
  Trash2,
  Upload,
} from "lucide-react";
import {
  api,
  notify,
  useAPI,
  useSave,
  type ClinicProfile,
  type User,
} from "./api";
import { ErrorBox, Loading, Password } from "./ui";

type ProfileState = ReturnType<typeof useAPI<ClinicProfile>>;

function ClinicDetails({
  saved,
  onSave,
}: {
  saved: ClinicProfile;
  onSave: (p: ClinicProfile) => void;
}) {
  const { busy, save, error, setError } = useSave();
  const [name, setName] = useState(saved.clinicName);
  const [whatsapp, setWhatsapp] = useState(saved.whatsappNumber);
  const [preview, setPreview] = useState(saved.logo);
  const [file, setFile] = useState<File>();
  const [reading, setReading] = useState(false);
  const picker = useRef<HTMLInputElement>(null);
  const changed =
    name.trim() !== saved.clinicName ||
    whatsapp.trim() !== saved.whatsappNumber ||
    !!file ||
    preview !== saved.logo;

  function chooseLogo(event: ChangeEvent<HTMLInputElement>) {
    const next = event.currentTarget.files?.[0];
    event.currentTarget.value = "";
    if (!next) return;
    if (!["image/jpeg", "image/png", "image/webp"].includes(next.type)) {
      setError("Choose a PNG, JPEG or WebP image.");
      return;
    }
    if (next.size > 2 * 1024 * 1024) {
      setError("The logo must be 2 MB or smaller.");
      return;
    }
    setError("");
    setReading(true);
    const reader = new FileReader();
    function invalid() {
      setError("Could not read this image. Choose a different logo.");
      setReading(false);
    }
    reader.onerror = invalid;
    reader.onload = () => {
      const image = new Image();
      image.onerror = invalid;
      image.onload = () => {
        setReading(false);
        if (image.naturalWidth > 4096 || image.naturalHeight > 4096) {
          setError("Choose a logo up to 4096 pixels wide and tall.");
          return;
        }
        setFile(next);
        setPreview(image.src);
      };
      image.src = String(reader.result);
    };
    reader.readAsDataURL(next);
  }

  function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!changed || reading) return;
    const form = new FormData();
    form.set("clinicName", name.trim());
    form.set("whatsappNumber", whatsapp.trim());
    form.set("version", String(saved.version));
    if (file) form.set("logo", file);
    else if (!preview && saved.logo) form.set("removeLogo", "true");
    save(async () => {
      const result = await api<ClinicProfile>("profile", form, "PUT");
      onSave(result);
      notify("Profile saved");
    });
  }
  return (
    <form onSubmit={submit} className="card padded stack clinic-details">
      <h2>
        <Building2 />
        Clinic details
      </h2>
      <div className="logo-row">
        <div className="logo-preview">
          {preview ? (
            <img src={preview} alt="Clinic logo preview" />
          ) : (
            <ImagePlus aria-hidden="true" />
          )}
        </div>
        <div className="logo-controls">
          <strong>Clinic logo</strong>
          <div className="actions">
            <input
              hidden
              type="file"
              name="logo"
              ref={picker}
              accept="image/png,image/jpeg,image/webp"
              onChange={chooseLogo}
              aria-label="Choose clinic logo"
            />
            <button
              type="button"
              className="secondary"
              disabled={busy || reading}
              onClick={() => picker.current?.click()}
            >
              <Upload />
              {reading ? "Reading…" : preview ? "Replace logo" : "Upload logo"}
            </button>
            {preview && (
              <button
                type="button"
                className="link danger"
                disabled={busy || reading}
                onClick={() => {
                  setFile(undefined);
                  setPreview("");
                  setError("");
                }}
              >
                <Trash2 />
                Remove logo
              </button>
            )}
          </div>
          <small>PNG, JPEG or WebP · Up to 2 MB</small>
        </div>
      </div>
      <label>
        Clinic name
        <input
          type="text"
          name="clinicName"
          autoComplete="organization"
          value={name}
          placeholder="Enter clinic name"
          maxLength={100}
          disabled={busy}
          onChange={(e) => setName(e.target.value)}
        />
      </label>
      <small>
        The name and logo appear in the portal header after sign-in.
      </small>
      <label>
        Clinic WhatsApp number
        <input
          type="tel"
          autoComplete="off"
          maxLength={24}
          value={whatsapp}
          onChange={(e) => setWhatsapp(e.currentTarget.value)}
          placeholder="+91 98765 43210"
        />
      </label>
      <small>
        Used for replies in follow-up drafts. Enter 10 digits for India or
        include the country code.
      </small>
      <ErrorBox error={error} />
      <div className="actions">
        <button className="primary" disabled={busy || !changed || reading}>
          <Check />
          {busy ? "Saving…" : "Save profile"}
        </button>
        {(changed || error) && (
          <button
            className="secondary"
            type="button"
            disabled={busy || reading}
            onClick={() => {
              setName(saved.clinicName);
              setWhatsapp(saved.whatsappNumber);
              setFile(undefined);
              setPreview(saved.logo);
              setError("");
            }}
          >
            Discard changes
          </button>
        )}
      </div>
    </form>
  );
}

function Account({
  user,
  update,
}: {
  user: User;
  update: (user: User) => void;
}) {
  const { save, busy, error } = useSave();
  function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const form = event.currentTarget;
    const body = Object.fromEntries(new FormData(form));
    save(async () => {
      update(await api<User>("account", body, "PUT"));
      form.reset();
      notify("Password updated");
    });
  }
  return (
    <form className="card padded stack" onSubmit={submit}>
      <h2>
        <ShieldCheck />
        Account access
      </h2>
      <label>
        Email ID
        <input readOnly autoComplete="username" value={user.email} />
      </label>
      <Password
        label="Current password"
        name="password"
        autoComplete="current-password"
        required
        placeholder="Enter current password"
      />
      <Password
        label="New password"
        name="newPassword"
        autoComplete="new-password"
        required
        minLength={12}
        placeholder="At least 12 characters"
      />
      <small>
        Changing your password signs out other devices. Sessions expire after 8
        hours.
      </small>
      <ErrorBox error={error} />
      <div>
        <button className="secondary" disabled={busy}>
          Change password
        </button>
      </div>
    </form>
  );
}

export function ProfilePage({
  user,
  update,
  profile,
  onLogout,
  loggingOut,
}: {
  user: User;
  update: (user: User) => void;
  profile: ProfileState;
  onLogout: () => void;
  loggingOut: boolean;
}) {
  return (
    <>
      <div className="page-title">
        <h1>Profile</h1>
        <div className="actions profile-actions">
          <InstallAPK />
          <button
            type="button"
            className="secondary"
            onClick={onLogout}
            disabled={loggingOut}
          >
            <LogOut />
            Logout
          </button>
        </div>
      </div>
      <div className="columns profile-page">
        {profile.data ? (
          <ClinicDetails
            key={profile.data.version}
            saved={profile.data}
            onSave={profile.replace}
          />
        ) : (
          <section className="card">
            <Loading state={profile} />
          </section>
        )}
        <Account user={user} update={update} />
      </div>
      <InstallApp />
    </>
  );
}
