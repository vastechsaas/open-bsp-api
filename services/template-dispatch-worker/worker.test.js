import { test } from "node:test";
import assert from "node:assert/strict";
import { start } from "./worker.js";

test("local broker carries only tracking ID", {
  skip: process.env.TEST_LOCAL_BROKER !== "1",
  timeout: 15000,
}, async () => {
  const id = crypto.randomUUID();
  const got = Promise.withResolvers();
  const worker = await start("amqp://127.0.0.1:35672", async (path, body) => {
    if (path === "lease") return { id };
    got.resolve(body);
  });
  try {
    assert.equal(await worker.tick(), id);
    assert.deepEqual(await got.promise, { id });
  } finally {
    await worker.stop();
  }
});
