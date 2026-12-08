import { assertEquals, assertThrows } from "jsr:@std/assert";
import { conversationLifecycleEnabled } from "./conversation_lifecycle.ts";
import { explicitTakeoverEnabled } from "./support_request.ts";
import { conversationEpisodesEnabled } from "./conversation_episode.ts";
import {
  isLinkedDeviceMessageId,
  linkedDeviceBotEnabled,
  linkedDeviceCapabilityIssues,
  requireLinkedDeviceCapabilities,
} from "./linked_device.ts";

const flow = {
  schema_version: 1,
  start_node_id: "start",
  nodes: [{ id: "start", type: "start", config: {} }, {
    id: "end",
    type: "end",
    config: {},
  }],
  edges: [{ id: "e", source: "start", target: "end", kind: "default" }],
};

Deno.test("QR canary requires both explicit flag and exact organization/account", () => {
  const names = [
    "WHATSAPP_WEB_CHATBOT_ENABLED",
    "WHATSAPP_WEB_CHATBOT_ACCOUNTS",
  ];
  const old = names.map((n) => Deno.env.get(n));
  try {
    Deno.env.set(names[0], "true");
    Deno.env.set(names[1], "org:whatsapp-web:923000000001");
    assertEquals(
      linkedDeviceBotEnabled("org", "whatsapp-web:923000000001"),
      true,
    );
    assertEquals(
      conversationLifecycleEnabled("org", "whatsapp-web:923000000001"),
      true,
    );
    assertEquals(
      explicitTakeoverEnabled("org", "whatsapp-web:923000000001"),
      true,
    );
    assertEquals(
      conversationEpisodesEnabled("org", "whatsapp-web:923000000001"),
      true,
    );
    assertEquals(
      linkedDeviceBotEnabled("other", "whatsapp-web:923000000001"),
      false,
    );
    assertEquals(
      linkedDeviceBotEnabled("org", "whatsapp-web:923000000002"),
      false,
    );
    Deno.env.set(names[1], "*");
    assertEquals(
      linkedDeviceBotEnabled("org", "whatsapp-web:923000000001"),
      false,
    );
    Deno.env.set(names[1], "");
    assertEquals(
      linkedDeviceBotEnabled("org", "whatsapp-web:923000000001"),
      false,
    );
  } finally {
    names.forEach((n, i) =>
      old[i] === undefined ? Deno.env.delete(n) : Deno.env.set(n, old[i]!)
    );
  }
});
Deno.test("QR provider identity stays scoped to its actual connected account", () => {
  assertEquals(
    isLinkedDeviceMessageId(
      "whatsapp-web:923000000001",
      "wmw.923000000001.abc",
    ),
    true,
  );
  assertEquals(
    isLinkedDeviceMessageId(
      "whatsapp-web:923000000001",
      "wmw.923000000002.abc",
    ),
    false,
  );
  assertEquals(
    isLinkedDeviceMessageId("whatsapp-web:923000000001", "wamid.abc"),
    false,
  );
  assertEquals(
    isLinkedDeviceMessageId("whatsapp-web:923000000001", "wmw.923000000001."),
    false,
  );
});
Deno.test("validated text flows are accepted, even unused unsupported nodes are reported by field", () => {
  assertEquals(linkedDeviceCapabilityIssues(flow), []);
  const invalid = {
    ...flow,
    nodes: [...flow.nodes, {
      id: "buttons",
      type: "interactive_buttons",
      config: {
        body: "Choose",
        buttons: [{ id: "one", title: "One" }],
      },
    }],
  };
  const issues = linkedDeviceCapabilityIssues(invalid);
  assertEquals(issues.length, 1);
  assertEquals(issues[0].node_id, "buttons");
  assertEquals(issues[0].path, ["nodes", 2, "type"]);
  assertThrows(
    () => requireLinkedDeviceCapabilities(invalid),
    Error,
    "UNSUPPORTED_LINKED_DEVICE_FLOW",
  );
});
