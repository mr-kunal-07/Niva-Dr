import {
  date,
  patientID,
  type ClinicProfile,
  type Patient,
  type Visit,
} from "./api";
export function downloadFile(blob: Blob, name: string) {
  const url = URL.createObjectURL(blob);
  const a = document.createElement("a");
  a.href = url;
  a.download = name;
  document.body.append(a);
  a.click();
  a.remove();
  setTimeout(() => URL.revokeObjectURL(url), 60000);
}

// Render locally so browser text shaping and installed fonts work for Hindi and mixed scripts.
export async function prescriptionFile(
  p: Patient,
  v: Visit,
  clinic: ClinicProfile,
) {
  const { PDFDocument } = await import("pdf-lib");
  const pdf = await PDFDocument.create();
  const canvas = document.createElement("canvas");
  canvas.width = 1240;
  canvas.height = 1754;
  const ctx = canvas.getContext("2d")!;
  await document.fonts.ready;
  const logo = new Image();
  if (clinic.logo) {
    logo.src = clinic.logo;
    await logo.decode();
  }
  let y = 0,
    page = 0;
  function start() {
    page++;
    ctx.fillStyle = "white";
    ctx.fillRect(0, 0, 1240, 1754);
    ctx.fillStyle = "#b84408";
    ctx.fillRect(0, 0, 1240, 16);
    if (clinic.logo) ctx.drawImage(logo, 80, 64, 90, 90);
    const offset = clinic.logo ? 190 : 80;
    ctx.font = "bold 44px sans-serif";
    ctx.fillText(clinic.clinicName || "Clinic", offset, 106, 1150 - offset);
    ctx.font = "26px sans-serif";
    ctx.fillText(
      "Prescription   /   " + date(v.visitedOn) + "   /   v" + v.version,
      offset,
      148,
    );
    ctx.fillStyle = "#e5e7eb";
    ctx.fillRect(80, 184, 1080, 2);
    ctx.fillStyle = "#111827";
    ctx.font = "bold 32px sans-serif";
    ctx.fillText(p.name, 80, 250, 1050);
    ctx.font = "26px sans-serif";
    ctx.fillText(
      patientID(p.number) +
        "    ·    DOB " +
        date(p.dob) +
        "    ·    " +
        p.gender,
      80,
      298,
      1050,
    );
    ctx.font = "22px sans-serif";
    ctx.fillText("Page " + page + "    ·    " + patientID(p.number), 80, 1670);
    ctx.fillText("Doctor’s signature ___________________", 714, 1670, 440);
    y = 390;
  }
  async function finish() {
    const img = await pdf.embedPng(canvas.toDataURL("image/png"));
    pdf
      .addPage([595, 842])
      .drawImage(img, { x: 0, y: 0, width: 595, height: 842 });
  }
  start();
  for (const [title, value] of [
    ["Rx   /   Treatment and medicines", v.treatment],
    ["Advice and precautions", v.advice],
    ["Follow-up date", v.followUp ? date(v.followUp) : ""],
  ]) {
    if (!value) continue;
    if (y > 1470) {
      await finish();
      start();
    }
    ctx.fillStyle = "#b84408";
    ctx.font = "bold 30px sans-serif";
    ctx.fillText(title, 80, y);
    y += 55;
    const lines: string[] = [];
    ctx.font = "29px sans-serif";
    for (const part of value.split("\n")) {
      let line = "";
      for (const word of part.split(/\s+/)) {
        const joined = line ? line + " " + word : word;
        if (ctx.measureText(joined).width <= 1070) {
          line = joined;
          continue;
        }
        if (line) lines.push(line);
        line = "";
        for (const char of word) {
          if (ctx.measureText(line + char).width > 1070) {
            lines.push(line);
            line = "";
          }
          line += char;
        }
      }
      lines.push(line);
    }
    for (const line of lines) {
      if (y > 1540) {
        await finish();
        start();
      }
      ctx.fillStyle = "#111827";
      ctx.font = "29px sans-serif";
      ctx.fillText(line, 80, y);
      y += 46;
    }
    y += 46;
  }
  await finish();
  return new File(
    [new Uint8Array(await pdf.save())],
    "Prescription-" +
      patientID(p.number) +
      "-" +
      v.visitedOn +
      "-v" +
      v.version +
      ".pdf",
    { type: "application/pdf" },
  );
}

export async function generatePrescription(
  p: Patient,
  v: Visit,
  clinic: ClinicProfile,
) {
  const file = await prescriptionFile(p, v, clinic);
  downloadFile(file, file.name);
}
