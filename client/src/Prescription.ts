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

// Keep the patient-facing fields explicit. Never use the internal visit summary
// here, which also contains clinical notes, billing and attached reports.
type PatientDetails = Pick<Patient, "name" | "number" | "dob" | "gender">;
type ReportDetails = Pick<
  Visit,
  "visitedOn" | "version" | "complaint" | "treatment" | "advice" | "followUp"
>;

// Render locally so browser text shaping and installed fonts work for Hindi and mixed scripts.
async function patientDocument(
  kind: "report" | "prescription",
  p: PatientDetails,
  v: ReportDetails,
  clinic: ClinicProfile,
) {
  const report = kind === "report";
  if (!report && !v.treatment?.trim())
    throw new Error(
      "A prescription requires treatment or medicine instructions.",
    );
  const { PDFDocument } = await import("pdf-lib");
  const pdf = await PDFDocument.create();
  pdf.setTitle(report ? "Consultation report" : "Prescription");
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
    if (clinic.logo) {
      const scale = 90 / Math.max(logo.naturalWidth, logo.naturalHeight);
      const w = logo.naturalWidth * scale,
        h = logo.naturalHeight * scale;
      ctx.drawImage(logo, 125 - w / 2, 109 - h / 2, w, h);
    }
    const offset = clinic.logo ? 190 : 80;
    if (report) {
      ctx.fillStyle = "#111827";
      ctx.font = "bold 42px sans-serif";
      ctx.fillText(clinic.clinicName || "Clinic", offset, 101, 855 - offset);
      ctx.fillStyle = "#b84408";
      ctx.font = "bold 30px sans-serif";
      ctx.fillText("Consultation report", offset, 148);
      ctx.textAlign = "right";
      ctx.fillStyle = "#475569";
      ctx.font = "bold 20px sans-serif";
      ctx.fillText("VISIT DATE", 1160, 94);
      ctx.fillStyle = "#111827";
      ctx.font = "bold 30px sans-serif";
      ctx.fillText(date(v.visitedOn), 1160, 142);
      ctx.textAlign = "left";
      ctx.fillStyle = "#f1f5f9";
      ctx.fillRect(80, 191, 1080, 141);
      ctx.fillStyle = "#111827";
      ctx.font = "bold 32px sans-serif";
      ctx.fillText(p.name, 109, 248, 753);
      ctx.textAlign = "right";
      ctx.font = "bold 26px sans-serif";
      ctx.fillText(patientID(p.number), 1131, 248, 238);
      ctx.textAlign = "left";
      ctx.fillStyle = "#475569";
      ctx.font = "25px sans-serif";
      ctx.fillText(
        "DOB " + date(p.dob) + "    ·    " + p.gender,
        109,
        295,
        1000,
      );

      ctx.fillStyle = "#cbd5e1";
      ctx.fillRect(80, 1586, 1080, 2);
      ctx.fillRect(780, 1652, 380, 2);
      ctx.fillStyle = "#475569";
      ctx.font = "22px sans-serif";
      ctx.fillText(
        "Page " +
          page +
          "    ·    " +
          patientID(p.number) +
          "    ·    Version " +
          v.version,
        80,
        1688,
        640,
      );
      ctx.fillText("Doctor’s signature", 780, 1688);
      y = 410;
      return;
    }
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
  function heading(title: string) {
    ctx.fillStyle = "#b84408";
    ctx.font = "bold 30px sans-serif";
    ctx.fillText(title, 80, y);
    if (report) {
      const left = Math.ceil(ctx.measureText(title).width) + 108;
      ctx.fillStyle = "#e2e8f0";
      ctx.fillRect(left, y - 10, 1160 - left, 2);
    }
    y += 55;
    ctx.fillStyle = "#111827";
    ctx.font = "29px sans-serif";
  }
  // Split very long unbroken words at visible character boundaries, especially
  // when using Devanagari conjuncts. Ordinary words move intact to a new line.
  const segments =
    typeof Intl.Segmenter === "function" ? new Intl.Segmenter() : null;
  start();
  for (const [title, value] of [
    ["Reason for visit", report ? v.complaint : ""],
    ["Rx   /   Treatment and medicines", v.treatment],
    ["Advice and precautions", v.advice],
    ["Follow-up date", v.followUp ? date(v.followUp) : ""],
  ]) {
    if (!value?.trim()) continue;
    if (y > 1470) {
      await finish();
      start();
    }
    heading(title);
    const lines: string[] = [];
    for (const part of value.split("\n")) {
      let line = "";
      for (const word of part.split(/\s+/)) {
        const joined = line ? line + " " + word : word;
        if (ctx.measureText(joined).width <= 1070) {
          line = joined;
          continue;
        }
        if (line) lines.push(line);
        line = word;
        if (ctx.measureText(word).width <= 1070) continue;
        line = "";
        const chars = segments
          ? Array.from(segments.segment(word), (item) => item.segment)
          : word;
        for (const char of chars) {
          if (ctx.measureText(line + char).width > 1070) {
            lines.push(line);
            line = "";
          }
          line += char;
        }
      }
      if (line) lines.push(line);
    }
    for (const line of lines) {
      if (y > 1540) {
        await finish();
        start();
        heading(title + "  ·  continued");
      }
      ctx.fillText(line, 80, y);
      y += 46;
    }
    y += 46;
  }
  await finish();
  return new File(
    [new Uint8Array(await pdf.save())],
    (report ? "Visit-report-" : "Prescription-") +
      patientID(p.number) +
      "-" +
      v.visitedOn +
      "-v" +
      v.version +
      ".pdf",
    { type: "application/pdf" },
  );
}

export async function downloadVisitReport(
  p: PatientDetails,
  v: ReportDetails,
  clinic: ClinicProfile,
) {
  const file = await patientDocument("report", p, v, clinic);
  downloadFile(file, file.name);
}

export function prescriptionFile(
  p: PatientDetails,
  v: ReportDetails,
  clinic: ClinicProfile,
) {
  return patientDocument("prescription", p, v, clinic);
}

export async function generatePrescription(
  p: Patient,
  v: Visit,
  clinic: ClinicProfile,
) {
  const file = await prescriptionFile(p, v, clinic);
  downloadFile(file, file.name);
}
