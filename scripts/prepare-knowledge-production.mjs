import { execFileSync } from "node:child_process";
import {
  copyFileSync,
  existsSync,
  mkdirSync,
  readFileSync,
  writeFileSync,
} from "node:fs";
import { createHash } from "node:crypto";
import { join, resolve } from "node:path";
const output = resolve(process.argv[2]);
mkdirSync(output, { recursive: true });
const hash = (data) =>
  createHash("sha256").update(data.toString().replaceAll("\r\n", "\n")).digest(
    "hex",
  );
const files = execFileSync("git", [
  "diff",
  "--name-only",
  "origin/main",
  "--",
  "supabase/functions",
], { encoding: "utf8" })
  .trim().split(/\r?\n/).filter((p) =>
    p && !p.endsWith("_test.ts") && !p.endsWith(".example") &&
    p !== "supabase/functions/deno.lock"
  );
// The regenerated schema types are a reviewed additive artifact as well.
if (!files.includes("supabase/functions/_shared/db_types.ts")) {
  files.push("supabase/functions/_shared/db_types.ts");
}
const manifest = [];
for (const file of files) {
  if (!existsSync(file)) throw Error("Missing release file " + file);
  let base = null;
  try {
    base = hash(
      execFileSync("git", ["show", "origin/main:" + file], {
        stdio: ["ignore", "pipe", "ignore"],
      }),
    );
  } catch { /* new file */ }
  const dest = join(output, "edge", file);
  mkdirSync(resolve(dest, ".."), { recursive: true });
  copyFileSync(file, dest);
  const reviewedLiveFile = {
    "supabase/functions/whatsapp-dispatcher/index.ts":
      "live-whatsapp-dispatcher.ts",
    "supabase/functions/whatsapp-dispatcher/payload.ts":
      "live-whatsapp-payload.ts",
  }[file];
  manifest.push({
    path: file,
    base,
    current: hash(readFileSync(file)),
    ...(reviewedLiveFile
      ? { reviewed_live: hash(readFileSync(join(output, reviewedLiveFile))) }
      : {}),
  });
}
writeFileSync(
  join(output, "edge-manifest.json"),
  JSON.stringify(manifest, null, 2),
);
const baselineTests = execFileSync("git", [
  "ls-tree",
  "-r",
  "--name-only",
  "origin/main",
  "--",
  "supabase/tests",
], { encoding: "utf8" }).trim().split(/\r?\n/).filter((p) =>
  p.endsWith(".sql")
);
mkdirSync(join(output, "baseline-tests"), { recursive: true });
for (const file of baselineTests) {
  writeFileSync(
    join(output, "baseline-tests", file.split("/").at(-1)),
    execFileSync("git", ["show", "origin/main:" + file]),
  );
}
console.log(
  "Prepared " + manifest.length +
    " scoped Edge files; no environment or credentials copied.",
);
