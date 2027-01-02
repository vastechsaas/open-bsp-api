import amqp from "amqplib";
import { setTimeout as delay } from "node:timers/promises";
import { pathToFileURL } from "node:url";

const queue = "socialconnect.staging.developer-api.v1";
const idPattern = /^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/i;
export async function start(broker, call) {
  const connection = await amqp.connect(broker, { timeout: 10000 });
  connection.on("error", () => console.error("Dispatch broker unavailable"));
  const channel = await connection.createConfirmChannel();
  channel.on("error", () => console.error("Dispatch channel unavailable"));
  await channel.assertQueue(queue, {
    durable: true,
    arguments: { "x-max-length": 500, "x-overflow": "reject-publish" },
  });
  await channel.prefetch(1);
  let stopping = false;
  const closed = () => {
    if (!stopping) process.exit(1);
  };
  connection.on("close", closed);
  channel.on("close", closed);
  await channel.consume(queue, async (msg) => {
    if (!msg) return closed();
    const id = msg.content.toString();
    if (!idPattern.test(id)) return channel.reject(msg, false);
    try {
      await call("consume", { id });
      channel.ack(msg);
    } catch {
      // Pending leases expire; fenced requests must never be blindly redelivered.
      channel.reject(msg, false);
      console.error("Dispatch attempt interrupted");
    }
    await delay(500);
  });
  return {
    async tick() {
      const { messageCount } = await channel.checkQueue(queue);
      if (messageCount >= 100) return;
      const { id } = await call("lease", {});
      if (!id) return;
      if (!idPattern.test(id)) throw Error("Invalid tracking ID");
      channel.sendToQueue(queue, Buffer.from(id), {
        persistent: true,
        messageId: id,
      });
      await channel.waitForConfirms();
      return id;
    },
    async stop() {
      stopping = true;
      await connection.close();
    },
  };
}

if (
  process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href
) {
  const { TEMPLATE_AMQP_URL: broker, TEMPLATE_DISPATCH_WORKER_KEY: key } =
    process.env;
  if (!broker?.startsWith("amqps://") || !/^[a-f0-9]{64}$/.test(key ?? "")) {
    throw Error("Invalid staging configuration");
  }
  const base =
    "https://acifbsuxmpdtlhbsvhlj.supabase.co/functions/v1/template-dispatch/";
  const worker = await start(broker, async (path, body) => {
    const res = await fetch(base + path, {
      method: "POST",
      redirect: "error",
      signal: AbortSignal.timeout(25000),
      headers: {
        Authorization: "Bearer " + key,
        "Content-Type": "application/json",
      },
      body: JSON.stringify(body),
    });
    if (!res.ok) throw Error("Dispatch unavailable");
    return res.json();
  }).catch(() => {
    console.error("Unable to start dispatch");
    process.exit(1);
  });
  for (;;) {
    try {
      await delay(await worker.tick() ? 500 : 5000);
    } catch {
      console.error("Publisher paused");
      await delay(15000);
    }
  }
}
