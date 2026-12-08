import { z } from "zod";
import { flowDefinitionV1Schema } from "./flow_definition.ts";

/** Linked-device identity is never a fabricated Cloud API phone_number_id. */
export const linkedDeviceAddress = z.string().regex(
  /^whatsapp-web:[1-9][0-9]{7,14}$/,
);
export const linkedDevicePeer = z.string().regex(
  /^(?:[1-9][0-9]{7,14}|[0-9]{1,32}@lid)$/,
);
export const linkedDeviceRevision = z.string().regex(/^[1-9][0-9]{0,17}$/)
  .refine((value) => BigInt(value) <= BigInt(Number.MAX_SAFE_INTEGER));

export function linkedDeviceBotEnabled(
  organizationId: string,
  address: string,
) {
  if (Deno.env.get("WHATSAPP_WEB_CHATBOT_ENABLED") !== "true") return false;
  const allowed = (Deno.env.get("WHATSAPP_WEB_CHATBOT_ACCOUNTS") ?? "")
    .split(",").map((entry) => entry.trim()).filter(Boolean);
  // No wildcard or empty-allowlist means-all behavior for this staged slice.
  return linkedDeviceAddress.safeParse(address).success &&
    allowed.includes(`${organizationId}:${address}`);
}

export type LinkedDeviceCapabilityIssue = {
  node_id: string;
  path: (string | number)[];
  code: "unsupported_linked_device_node";
  message: string;
};

/** Check the complete immutable definition, including unreachable nodes. */
export function linkedDeviceCapabilityIssues(
  definition: unknown,
): LinkedDeviceCapabilityIssue[] {
  const flow = flowDefinitionV1Schema.parse(definition);
  const supported = new Set([
    "start",
    "end",
    "send_message",
    "collect_input",
    "condition",
    "text_menu",
    "assign_agent",
    "webhook",
  ]);
  return flow.nodes.flatMap((node, index) =>
    supported.has(node.type) ? [] : [{
      node_id: node.id,
      path: ["nodes", index, "type"],
      code: "unsupported_linked_device_node" as const,
      message:
        "WhatsApp Web chatbots support text and numbered menus. Replace this node with a supported text node before activation.",
    }]
  );
}

export function requireLinkedDeviceCapabilities(definition: unknown) {
  const issues = linkedDeviceCapabilityIssues(definition);
  if (issues.length) {
    throw Object.assign(new Error("UNSUPPORTED_LINKED_DEVICE_FLOW"), {
      issues,
    });
  }
}

/** Correlate a provider ID to the actual connected account, not its timing. */
export function isLinkedDeviceMessageId(address: string, id: string) {
  if (!linkedDeviceAddress.safeParse(address).success || id.length > 512) {
    return false;
  }
  return id.startsWith(`wmw.${address.slice("whatsapp-web:".length)}.`) &&
    id.length > `wmw.${address.slice("whatsapp-web:".length)}.`.length;
}
