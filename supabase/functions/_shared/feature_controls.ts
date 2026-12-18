import type { SupabaseClient } from "@supabase/supabase-js";

export class AIFeatureUnavailable extends Error {
  constructor() {
    super("AI module is unavailable for this organization");
  }
}

/** Always recheck before provider calls/tools; never cache across turns. */
export async function requireAIAvailable(
  client: SupabaseClient,
  organizationId: string,
  expectedRevision?: number,
): Promise<number> {
  const { data, error } = await client.rpc("ai_feature_authorization", {
    p_organization_id: organizationId,
  });
  if (error) throw new Error("AI availability could not be verified");
  if (
    typeof data !== "number" || !Number.isSafeInteger(data) ||
    (expectedRevision !== undefined && data !== expectedRevision)
  ) {
    throw new AIFeatureUnavailable();
  }
  return data;
}

/** The stored message, not a queue/webhook body, determines feature eligibility. */
export async function featureSendAllowed(
  client: SupabaseClient,
  messageId: string,
) {
  const { data, error } = await client.rpc("authorize_feature_message_send", {
    p_message_id: messageId,
  });
  if (error) {
    throw new Error("Message feature authorization could not be verified");
  }
  return data === true;
}
