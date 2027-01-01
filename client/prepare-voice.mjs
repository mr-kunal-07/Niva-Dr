// Only the build contacts upstream. The browser always fetches from Niva.
import { createHash } from "node:crypto";
import { readFile, writeFile, mkdir } from "node:fs/promises";

const root = new URL("public/tinyasr/", import.meta.url);
const manifest = JSON.parse(
  await readFile(new URL("src/tinyAssets.json", import.meta.url)),
);
const engine =
  "https://raw.githubusercontent.com/dkaraush/tinyasr/82df8aaa266baacd80f54f80459028dd24e55b31/web/";
const models =
  "https://huggingface.co/TelegramMessenger/TinyASR/resolve/688bb321efd4609a4ff1378647faba0a6ce4e48e/models/";
const sha = (bytes) => createHash("sha256").update(bytes).digest("hex");

await mkdir(root, { recursive: true });
await Promise.all(
  Object.values(manifest).map(async ({ name, hash }) => {
    const target = new URL(name, root);
    const existing = await readFile(target).catch(() => null);
    if (existing && sha(existing) === hash) return;
    if (process.argv.includes("--offline"))
      throw Error("Missing or invalid TinyASR file: " + name);
    console.log("Preparing verified TinyASR asset", name);
    const url = (name.endsWith(".wasm") ? engine : models) + name;
    for (let attempt = 1; ; attempt++) {
      try {
        const res = await fetch(url, { signal: AbortSignal.timeout(240000) });
        if (!res.ok) throw Error(name + " HTTP " + res.status);
        const bytes = Buffer.from(await res.arrayBuffer());
        if (sha(bytes) !== hash) throw Error("Checksum mismatch: " + name);
        await writeFile(target, bytes);
        return;
      } catch (e) {
        if (attempt === 3) throw e;
        await new Promise((resolve) => setTimeout(resolve, attempt * 1500));
      }
    }
  }),
);
