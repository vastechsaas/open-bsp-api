import { z } from "zod";
import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database, Json } from "../_shared/supabase.ts";
import { callingEnabled } from "../whatsapp-calling/core.ts";

const callSchema = z.object({
  id: z.string().min(1).max(256),
  event: z.enum(["connect", "terminate"]),
  direction: z.enum(["USER_INITIATED", "BUSINESS_INITIATED"]).optional(),
  from: z.string().max(256).optional(),
  from_user_id: z.string().max(256).optional(),
  timestamp: z.coerce.number().int().positive().max(4_102_444_800),
  status: z.string().max(64).optional(),
  session: z.object({
    sdp_type: z.literal("offer"),
    sdp: z.string().startsWith("v=0").max(131072),
  }).optional(),
});
const valueSchema = z.object({
  messaging_product: z.literal("whatsapp"),
  metadata: z.object({ phone_number_id: z.string().regex(/^\d{5,32}$/) }),
  calls: z.array(z.unknown()).max(20),
});

export function parseInboundCall(raw: unknown) {
  const result = callSchema.safeParse(raw);
  if (!result.success) return null;
  const call = result.data;
  if (call.direction === "BUSINESS_INITIATED") return null;
  // Missing direction is used by Meta's inbound connect example. An offer is
  // still required; outbound connect events carry an answer and are excluded.
  if (call.event === "connect" && !call.session) return null;
  const contact = call.from ?? call.from_user_id;
  if (!contact) return null;
  return {
    id: call.id,
    event: call.event,
    contact,
    timestamp: new Date(call.timestamp * 1000).toISOString(),
    ...(call.status ? { status: call.status.toUpperCase() } : {}),
    ...(call.session ? { sdp: call.session.sdp } : {}),
  };
}

/** Invoke ONLY after raw-body signature validation; never log call value/SDP. */
export async function retainIncomingCalls(
  client: SupabaseClient<Database>,
  waba: string,
  raw: unknown,
) {
  const value = valueSchema.safeParse(raw);
  if (!value.success) return;
  const phone = value.data.metadata.phone_number_id;
  const { data: accounts } = await client.from("organizations_addresses")
    .select("organization_id,extra,status").eq("service", "whatsapp")
    .eq("address", phone).throwOnError();
  const matches = accounts.filter((a) =>
    a.status === "connected" &&
    (a.extra as { waba_id?: string })?.waba_id === waba
  );
  if (matches.length !== 1) return;
  if (!callingEnabled(matches[0].organization_id)) return;
  for (const rawCall of value.data.calls) {
    const event = parseInboundCall(rawCall);
    if (!event) continue;
    // Await commit before the caller acknowledges the webhook. Duplicate
    // events are safe, including delivery after a worker/browser restart.
    await client.rpc("ingest_whatsapp_call", {
      p_phone: phone,
      p_waba: waba,
      p_event: event as Json,
    }).throwOnError();
  }
}
