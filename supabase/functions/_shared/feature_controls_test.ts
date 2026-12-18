import { assertEquals, assertRejects } from "jsr:@std/assert";
import type { SupabaseClient } from "@supabase/supabase-js";
import {
  AIFeatureUnavailable,
  featureSendAllowed,
  requireAIAvailable,
} from "./feature_controls.ts";
import { ChatCompletionsHandler } from "../agent-client/protocols/chat-completions.ts";
import { ResponsesHandler } from "../agent-client/protocols/responses.ts";
import { A2AHandler } from "../agent-client/protocols/a2a.ts";

const mock = (data: unknown, error: unknown = null) =>
  ({
    rpc: () => Promise.resolve({ data, error }),
  }) as unknown as SupabaseClient;
Deno.test("AI availability fails closed on disabled state, RPC failures and stale control revisions", async () => {
  assertEquals(await requireAIAvailable(mock(3), "org"), 3);
  await assertRejects(
    () => requireAIAvailable(mock(null), "org"),
    AIFeatureUnavailable,
  );
  await assertRejects(
    () => requireAIAvailable(mock(4), "org", 3),
    AIFeatureUnavailable,
  );
  await assertRejects(
    () => requireAIAvailable(mock(3, { code: "database_error" }), "org"),
    Error,
    "could not be verified",
  );
  assertEquals(await featureSendAllowed(mock(false), "message"), false);
  assertEquals(await featureSendAllowed(mock(null), "message"), false);
  assertEquals(await featureSendAllowed(mock(true), "message"), true);
});
Deno.test("Every AI protocol blocks custom-key and credited requests before any provider or billing access", async () => {
  const original = globalThis.fetch;
  let calls = 0;
  globalThis.fetch = () => {
    calls++;
    throw Error("Unexpected provider request");
  };
  try {
    for (const key of [undefined, "custom-fixture-key"]) {
      const context = {
        organization: { id: "org" },
        agent: {
          id: "agent",
          extra: { api_url: "https://provider.example.invalid", api_key: key },
        },
        messages: [],
        conversation: {},
      };
      for (const kind of [ChatCompletionsHandler, ResponsesHandler]) {
        const handler = new kind([], context as never, mock(null));
        await assertRejects(
          () => handler.sendRequest({} as never),
          AIFeatureUnavailable,
        );
      }
      const handler = new A2AHandler(context as never, mock(null));
      await assertRejects(
        () => handler.sendRequest({} as never),
        AIFeatureUnavailable,
      );
    }
    assertEquals(calls, 0);
  } finally {
    globalThis.fetch = original;
  }
});
