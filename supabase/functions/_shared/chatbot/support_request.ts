import { z } from "zod";
import { conversationLifecycleEnabled } from "./conversation_lifecycle.ts";
import { linkedDeviceBotEnabled } from "./linked_device.ts";

export const supportRequestSchema = z.object({
  id: z.uuid(),
  status: z.enum(["waiting", "handling", "resolved", "released"]),
  target: z.union([
    z.object({ agent_id: z.uuid() }).strict(),
    z.object({ routing_queue_id: z.uuid() }).strict(),
  ]),
  source_wamid: z.string().max(512).regex(
    /^(?:wamid\.|wmw\.[1-9][0-9]{7,14}\.).+/,
  ),
  requested_at: z.string().datetime({ offset: true }),
  reason: z.string().max(4096),
  handled_by_agent_id: z.uuid().optional(),
}).strict();

export function explicitTakeoverEnabled(
  organizationId: string,
  address?: string,
): boolean {
  if (address && linkedDeviceBotEnabled(organizationId, address)) return true;
  const tenants = (Deno.env.get("NODE_EXPLICIT_TAKEOVER_ORGANIZATIONS") ?? "")
    .split(",");
  return conversationLifecycleEnabled(organizationId) &&
    Deno.env.get("NODE_EXPLICIT_TAKEOVER_ENABLED") === "true" &&
    (tenants.includes("*") || tenants.includes(organizationId));
}
