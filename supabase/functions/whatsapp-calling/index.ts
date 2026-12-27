import {
  createClient,
  createUnsecureClient,
  type Json,
  type WhatsAppOrganizationAddressExtra,
} from "../_shared/supabase.ts";
import {
  callIceServers,
  callingEnabled,
  controlMetaCall,
  readCallingJson,
  requestSchema,
} from "./core.ts";

const headers = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization,apikey,content-type,x-client-info",
  "Access-Control-Allow-Methods": "POST,OPTIONS",
  "Cache-Control": "no-store",
  "Referrer-Policy": "no-referrer",
};
const reply = (body: unknown, status = 200) =>
  Response.json(body, { status, headers });

type Call = {
  id: string;
  organization_id: string;
  organization_address: string;
  provider_call_id: string;
};
type Reservation = {
  execute: boolean;
  state?: string;
  call: Call;
  request_id: string;
  answer?: string;
};

async function execute(
  service: ReturnType<typeof createUnsecureClient>,
  reservation: Reservation,
  action: "pre_accept" | "accept" | "reject" | "terminate",
) {
  const c = reservation.call;
  const { data: account } = await service.from("organizations_addresses")
    .select("extra").eq("organization_id", c.organization_id)
    .eq("address", c.organization_address).eq("service", "whatsapp")
    .maybeSingle().throwOnError();
  const extra = account?.extra as
    | WhatsAppOrganizationAddressExtra & {
      messaging_account_id?: string;
    }
    | null;
  const result = await controlMetaCall({
    phone: c.organization_address,
    call: c.provider_call_id,
    action,
    answer: reservation.answer,
    accessToken: extra?.access_token ??
      Deno.env.get("META_SYSTEM_USER_ACCESS_TOKEN") ?? "",
    messagingAccountId: extra?.messaging_account_id,
  });
  const { data } = await service.rpc("finish_whatsapp_call_action", {
    p_request_id: reservation.request_id,
    p_result: result.result,
    p_error_category: result.category,
  }).throwOnError();
  return { call: data, result: result.result, category: result.category };
}

Deno.serve(async (request) => {
  if (request.method === "OPTIONS") return new Response(null, { headers });
  if (request.method !== "POST") {
    return reply({ error: "Method not allowed" }, 405);
  }
  try {
    const path = new URL(request.url).pathname;
    if (path.endsWith("/cleanup")) {
      const token = Deno.env.get("WHATSAPP_CALLING_WORKER_TOKEN");
      if (
        !token || request.headers.get("Authorization") !== `Bearer ${token}`
      ) {
        return reply({ error: "Unauthorized" }, 401);
      }
      const service = createUnsecureClient();
      // Cleanup still runs when new call setup is disabled.
      for (let n = 0; n < 5; n++) {
        const { data } = await service.rpc("claim_whatsapp_call_cleanup")
          .throwOnError();
        const reservation = data as unknown as Reservation | null;
        if (!reservation) break;
        if (reservation.execute) {
          await execute(service, reservation, "terminate");
        }
      }
      return reply({ ok: true });
    }
    const input = requestSchema.safeParse(await readCallingJson(request));
    if (!input.success) return reply({ error: "Invalid call request" }, 400);
    if (!request.headers.get("Authorization")?.startsWith("Bearer ")) {
      return reply({ error: "Sign in required" }, 401);
    }
    const userClient = createClient(request);
    const { data: { user }, error: userError } = await userClient.auth
      .getUser();
    if (userError || !user) return reply({ error: "Sign in required" }, 401);
    const body = input.data;
    const organization = body.organization_id;
    // Also authorize list requests when disabled, without disclosing other orgs.
    const { data: membership } = await userClient.rpc(
      "get_current_human_agent_id",
      {
        p_organization_id: organization,
      },
    ).throwOnError();
    if (!membership) {
      return reply({ error: "Organization access required" }, 403);
    }
    const enabled = callingEnabled(organization);
    if (body.operation === "current" || body.operation === "history") {
      if (!enabled && body.operation === "current") {
        return reply({ enabled: false, rows: [], total: 0 });
      }
      const { data } = await userClient.rpc("list_whatsapp_calls_page", {
        p_organization_id: organization,
        p_page: body.operation === "history" ? body.page : 1,
        p_page_size: body.operation === "history" ? body.page_size : 50,
        p_conversation_id: body.operation === "history"
          ? body.conversation_id
          : undefined,
        p_current_only: body.operation === "current",
      }).throwOnError();
      return reply({
        enabled,
        rows: data?.map((r) => r.call) ?? [],
        total: data?.[0]?.total_count ?? 0,
      });
    }
    // A call ID is checked against both RLS and the requested organization.
    const { data: call } = await userClient.from("whatsapp_calls")
      .select("id").eq("organization_id", organization).eq("id", body.call_id)
      .maybeSingle().throwOnError();
    if (!call) return reply({ error: "Call unavailable" }, 403);
    if (body.operation === "heartbeat") {
      const { data } = await userClient.rpc("heartbeat_whatsapp_call", {
        p_call_id: body.call_id,
        p_session: body.session_id,
      }).throwOnError();
      return reply({ alive: enabled && data === true });
    }
    // Even with setup disabled, an authorized owner can end their existing call.
    if (
      !enabled && !(body.operation === "action" && body.action === "terminate")
    ) {
      return reply({ error: "Calling unavailable" }, 403);
    }
    if (body.operation === "claim") {
      let ice;
      try {
        ice = await callIceServers(user.id);
      } catch {
        return reply({ error: "Calling relay is not configured" }, 503);
      }
      const { data } = await userClient.rpc("claim_whatsapp_call", {
        p_call_id: body.call_id,
        p_session: body.session_id,
        p_expected_revision: body.revision,
      }).throwOnError();
      return reply({ ...(data as Record<string, Json>), ice_servers: ice });
    }
    const { data } = await userClient.rpc("reserve_whatsapp_call_action", {
      p_call_id: body.call_id,
      p_session: body.session_id,
      p_request_id: body.request_id,
      p_action: body.action,
      p_sdp: body.sdp,
    }).throwOnError();
    const reservation = data as unknown as Reservation;
    if (!reservation.execute) {
      return reply(
        { call: reservation.call, result: reservation.state },
        reservation.state === "succeeded" ? 200 : 409,
      );
    }
    if (body.action === "pre_accept" || body.action === "accept") {
      const { data: stillOwned } = await userClient.rpc(
        "heartbeat_whatsapp_call",
        {
          p_call_id: body.call_id,
          p_session: body.session_id,
        },
      ).throwOnError();
      if (!stillOwned) {
        await createUnsecureClient().rpc("finish_whatsapp_call_action", {
          p_request_id: reservation.request_id,
          p_result: "failed",
          p_error_category: "credentials",
        }).throwOnError();
        return reply({ error: "Call access unavailable" }, 403);
      }
    }
    const result = await execute(
      createUnsecureClient(),
      reservation,
      body.action,
    );
    return reply(result, result.result === "succeeded" ? 200 : 502);
  } catch (error) {
    const code = (error as { code?: string })?.code;
    const status = code === "42501"
      ? 403
      : code === "40001"
      ? 409
      : code === "22023" || error instanceof SyntaxError
      ? 400
      : 503;
    // No provider error body, SDP, caller payload or credential is logged.
    return reply({
      error: status === 409
        ? "Call changed; refresh its state"
        : status === 403
        ? "Call access unavailable"
        : "Call operation unavailable",
    }, status);
  }
});
