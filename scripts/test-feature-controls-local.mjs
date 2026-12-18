import { readdirSync, readFileSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { spawnSync } from "node:child_process";

// Exercise the unapplied generated migration transactionally before recording
// it locally. No remote connection, persistent fixtures or webhook effects.
const migrations = readdirSync("supabase/migrations").filter((x) =>
  x.endsWith("_trello106_organization_feature_controls.sql")
);
if (migrations.length !== 1) {
  throw Error("Expected exactly one generated feature migration");
}
const migration = readFileSync("supabase/migrations/" + migrations[0], "utf8");
const tests = process.argv.slice(2);
if (!tests.length) tests.push("organization_feature_controls.sql");
let failed = false;
for (const test of tests) {
  if (!/^[a-z0-9_]+\.sql$/.test(test)) throw Error("Invalid local test name");
  const fixture = readFileSync("supabase/tests/" + test, "utf8").replace(
    /^begin;\s*/i,
    "",
  ).replace(/rollback;\s*$/i, "");
  const result = spawnSync("docker", [
    "exec",
    "-i",
    "supabase_db_open-bsp-api",
    "psql",
    "-X",
    "-U",
    "postgres",
    "-d",
    "postgres",
    "-v",
    "ON_ERROR_STOP=1",
  ], {
    input: "begin;\n" + migration + "\n" + fixture + "\nrollback;\n",
    encoding: "utf8",
    maxBuffer: 8 * 1024 * 1024,
  });
  const log = (result.stdout ?? "") + (result.stderr ?? "");
  writeFileSync(join(tmpdir(), "trello106-" + test + ".log"), log);
  const errors = log.split(/\r?\n/).filter((x) =>
    /^\s*(not ok|ERROR:|DETAIL:|#)/.test(x)
  );
  const ok = result.status === 0 && !/^\s*not ok /m.test(log);
  console.log((ok ? "PASS " : "FAIL ") + test);
  if (!ok) {
    console.log(errors.join("\n"));
    failed = true;
  }
}
if (failed) process.exitCode = 1;
