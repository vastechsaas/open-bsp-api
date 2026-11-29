// Transfer the new bridge token privately and configure only the staging project.
import { execFileSync } from "node:child_process";
import { chmodSync, readFileSync, unlinkSync, writeFileSync } from "node:fs";
import { basename, join, resolve } from "node:path";
const directory = process.argv[2];
const key = process.argv[3];
const staging = "acifbsuxmpdtlhbsvhlj";
if (
  !directory || !key ||
  !basename(directory).startsWith("whatsapp-web-staging-backup-") ||
  readFileSync("supabase/.temp/project-ref", "utf8").trim() !== staging
) {
  throw new Error(
    "Use the private staging backup directory and a valid staging link",
  );
}
const options = [
  "-i",
  key,
  "-o",
  "BatchMode=yes",
  "-o",
  "StrictHostKeyChecking=yes",
  "-o",
  "ConnectTimeout=12",
];
const server = "ubuntu@92.5.160.129";
const remote =
  "/tmp/openbsp-whatsapp-web-stage.gnbUVz/staging-token-transfer.env";
execFileSync("ssh", [
  ...options,
  server,
  "sudo -n install -m 0600 -o ubuntu -g ubuntu /opt/openbsp/whatsapp-web-staging/runtime.env " +
  remote,
], { stdio: "pipe" });
const input = join(directory, "bridge-token.env");
execFileSync("scp", [...options, server + ":" + remote, input], {
  stdio: "pipe",
});
const token = readFileSync(input, "utf8").match(
  /^BRIDGE_TOKEN=([a-f0-9]{64})$/m,
)?.[1];
if (!token) throw new Error("Invalid dedicated staging token file");
const envFile = join(directory, "staging-functions.env");
writeFileSync(
  envFile,
  "WHATSAPP_WEB_URL=https://socialbase.socialconnect.vastech.biz/whatsapp-web-staging\nWHATSAPP_WEB_RECEIVER_URL=https://" +
    staging +
    ".supabase.co/functions/v1/whatsapp-web-webhook/session\nWHATSAPP_WEB_TOKEN=" +
    token + "\n",
  { mode: 0o600 },
);
if (process.platform !== "win32") chmodSync(envFile, 0o600);
execFileSync(process.execPath, [
  resolve("node_modules/supabase/dist/supabase.js"),
  "secrets",
  "set",
  "--project-ref",
  staging,
  "--env-file",
  envFile,
], { stdio: "pipe" });
unlinkSync(input);
execFileSync("ssh", [
  ...options,
  server,
  "test -f " + remote + " && unlink " + remote,
], { stdio: "pipe" });
console.log(
  "Three WhatsApp Web settings configured for staging only; temporary transfer copies removed. Canonical bridge token and private deployment record retained.",
);
