import { createUnsecureClient } from "./supabase.ts";
import {
  configuration,
  TikTokError,
  tiktokRequest,
  type TikTokToken,
  tokenFields,
} from "./tiktok.ts";

/** Serialized refresh; a stale refresh must not overwrite a reconnect/disconnect. */
export async function tiktokCredential(
  client: ReturnType<typeof createUnsecureClient>,
  organizationId: string,
  address: string,
) {
  const { data: current } = await client.from("tiktok_credentials").select().eq(
    "organization_id",
    organizationId,
  ).eq("address", address).single().throwOnError();
  if (Date.parse(current.expires_at) > Date.now() + 8 * 60 * 60 * 1000) {
    return current;
  }
  const { data: claimed } = await client.from("tiktok_credentials").update({
    refresh_lease_until: new Date(Date.now() + 60000).toISOString(),
  })
    .eq("organization_id", organizationId).eq("address", address).eq(
      "revision",
      current.revision,
    )
    .lt("refresh_lease_until", new Date().toISOString()).select().maybeSingle()
    .throwOnError();
  if (!claimed) throw new Error("TikTok token refresh is in progress");
  try {
    if (Date.parse(claimed.refresh_expires_at) <= Date.now()) {
      throw new TikTokError(40105);
    }
    const config = configuration();
    const token = await tiktokRequest<TikTokToken>(
      "/tt_user/oauth2/refresh_token/",
      {
        body: {
          client_id: config.appId,
          client_secret: config.secret,
          grant_type: "refresh_token",
          refresh_token: claimed.refresh_token,
        },
      },
    );
    token.open_id ??= current.open_id;
    token.refresh_token ??= current.refresh_token;
    if (token.open_id !== current.open_id) {
      throw new Error("TikTok token account mismatch");
    }
    const fields = tokenFields(token);
    const { data: saved } = await client.from("tiktok_credentials").update({
      ...fields,
      revision: claimed.revision + 1,
      refresh_lease_until: new Date(0).toISOString(),
    })
      .eq("organization_id", organizationId).eq("address", address).eq(
        "revision",
        claimed.revision,
      ).select().maybeSingle().throwOnError();
    if (!saved) {
      throw new Error("TikTok connection changed during token refresh");
    }
    return saved;
  } catch (error) {
    if (error instanceof TikTokError && error.code === 40105) {
      await client.from("organizations_addresses").update({
        extra: { needs_reauth: new Date().toISOString() },
      })
        .eq("organization_id", organizationId).eq("address", address).eq(
          "status",
          "connected",
        );
    }
    throw error;
  } finally {
    await client.from("tiktok_credentials").update({
      refresh_lease_until: new Date(Date.now() + 120000).toISOString(),
    })
      .eq("organization_id", organizationId).eq("address", address).eq(
        "revision",
        claimed.revision,
      );
  }
}
