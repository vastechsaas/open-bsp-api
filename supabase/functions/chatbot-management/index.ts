import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { type Context, Hono } from "@hono/hono";
import { cors } from "jsr:@hono/hono/cors";
import { HTTPException } from "jsr:@hono/hono/http-exception";
import { type SupabaseClient, type User } from "@supabase/supabase-js";
import { z } from "zod";
import * as log from "../_shared/logger.ts";
import {
  compileFlowDefinition,
  type FlowDefinitionV1,
} from "../_shared/chatbot/mod.ts";
import {
  type ApiKeyRow,
  createApiClient,
  createClient,
  createUnsecureClient,
  type Database,
  type Json,
} from "../_shared/supabase.ts";
import {
  activateDeploymentPayloadSchema,
  createFlowPayloadSchema,
  createWebhookCredentialPayloadSchema,
  deploymentPayloadSchema,
  duplicateFlowPayloadSchema,
  organizationPayloadSchema,
  publishDraftPayloadSchema,
  renameFlowPayloadSchema,
  saveDraftPayloadSchema,
  simulateFlowPayloadSchema,
  validateDraftPayloadSchema,
} from "./payload.ts";
import {
  assignedHumanAgentIds,
  findUnavailableAgentIssues,
  findUnavailableRoutingQueueIssues,
  routingQueueIds,
} from "./agent_references.ts";
import { simulateChatbotFlow } from "./simulation.ts";
import {
  nodeBridgeConnection,
  nodeBridgePhaseId,
  nodeBridgeRequest,
} from "../_shared/chatbot/node_bridge_client.ts";
import {
  bridgeDefinitionHash,
  translatePublishedDefinition,
} from "../_shared/chatbot/node_bridge_translation.ts";
import { processNodeBridgeOperation } from "../_shared/chatbot/node_bridge_processor.ts";
import {
  linkedDeviceBotEnabled,
  linkedDeviceCapabilityIssues,
} from "../_shared/chatbot/linked_device.ts";
import { conversationLifecycleEnabled } from "../_shared/chatbot/conversation_lifecycle.ts";
import { lifecycleFresh } from "../_shared/chatbot/lifecycle_snapshot.ts";
import {
  explicitTakeoverEnabled,
  supportRequestSchema,
} from "../_shared/chatbot/support_request.ts";
import {
  conversationReservationError,
} from "../_shared/chatbot/takeover_readiness.ts";

type AppEnv = {
  Variables: {
    supabase: SupabaseClient<Database>;
    user: User;
    apiKey: ApiKeyRow;
    actorAgentId: string | null;
  };
};

type DatabaseError = {
  code?: string;
  message?: string;
  details?: string;
  hint?: string;
};

type OrganizationRole = Database["public"]["Enums"]["role"];

declare const EdgeRuntime: { waitUntil(promise: Promise<unknown>): void };

const app = new Hono<AppEnv>();

app.use("*", cors());

app.onError((error, c) => {
  if (error instanceof z.ZodError) {
    return c.json({
      message: "Invalid request payload",
      issues: error.issues,
    }, 400);
  }

  if (error instanceof HTTPException) {
    log.error(
      `${c.req.method} ${c.req.path} -> ${error.status}: ${error.message}`,
      error.cause,
    );
    return c.json({
      message: error.message,
      cause: error.cause as Json,
    }, error.status);
  }

  log.error(`Unhandled error on ${c.req.method} ${c.req.path}`, error);
  return c.json({ message: "Internal Server Error" }, 500);
});

app.use("*", async (c, next) => {
  const token = c.req.header("Authorization")?.replace("Bearer ", "");

  if (!token) {
    throw new HTTPException(401, {
      message: "Missing authorization token",
    });
  }

  if (token.startsWith("eyJ")) {
    const client = createClient(c.req.raw);
    const { data: { user }, error } = await client.auth.getUser();

    if (error || !user) {
      throw new HTTPException(401, {
        message: "Invalid JWT",
        cause: error,
      });
    }

    c.set("user", user);
    c.set("supabase", client);
    await next();
    return;
  }

  const client = createApiClient(c.req.raw);
  const { data: apiKey, error } = await client
    .from("api_keys")
    .select()
    .eq("key", token)
    .maybeSingle();

  if (error || !apiKey) {
    throw new HTTPException(401, {
      message: "Invalid API key",
      cause: error,
    });
  }

  c.set("apiKey", apiKey);
  c.set("supabase", client);
  await next();
});

function requireAdmin(
  c: Context<AppEnv>,
  next: () => Promise<void>,
): Promise<void> {
  return authorizeBuilder(c, next, "manage");
}

function requireMember(
  c: Context<AppEnv>,
  next: () => Promise<void>,
): Promise<void> {
  return authorizeBuilder(c, next, "view");
}

async function authorizeBuilder(
  c: Context<AppEnv>,
  next: () => Promise<void>,
  permission: "view" | "manage",
): Promise<void> {
  const organizationId = organizationPayloadSchema.parse(
    c.req.method === "GET"
      ? { organization_id: c.req.query("organization_id") }
      : await c.req.raw.clone().json(),
  ).organization_id;
  const { data: allowed, error } = await c.get("supabase").rpc(
    "has_module_permission",
    {
      p_organization_id: organizationId,
      p_module: "chatbot_builder",
      p_permission: permission,
    },
  );
  if (error || !allowed) {
    throw new HTTPException(403, {
      message: `Chatbot Builder ${permission} permission is required`,
      cause: error,
    });
  }
  const user = c.get("user");
  if (user) {
    const { data: actor, error: actorError } = await serviceClient().from(
      "agents",
    )
      .select("id").eq("organization_id", organizationId).eq("user_id", user.id)
      .eq("ai", false).maybeSingle();
    if (actorError || !actor) {
      throw new HTTPException(403, {
        message: "Organization membership required",
      });
    }
    c.set("actorAgentId", actor.id);
  } else c.set("actorAgentId", null);
  await next();
}

async function authorizeOrganization(
  c: Context<AppEnv>,
  next: () => Promise<void>,
  roles: OrganizationRole[],
): Promise<void> {
  const organizationId = c.req.method === "GET"
    ? organizationPayloadSchema.parse({
      organization_id: c.req.query("organization_id"),
    }).organization_id
    : organizationPayloadSchema.parse(
      await c.req.raw.clone().json(),
    ).organization_id;

  const user = c.get("user");
  if (user) {
    const { data: agent, error } = await c.get("supabase")
      .from("agents")
      .select("id")
      .eq("user_id", user.id)
      .eq("organization_id", organizationId)
      .in("extra->>role", roles)
      .maybeSingle();

    if (error || !agent) {
      throw new HTTPException(403, {
        message: "Administrator access is required for this organization",
        cause: error,
      });
    }

    c.set("actorAgentId", agent.id);
    await next();
    return;
  }

  const apiKey = c.get("apiKey");
  if (
    !apiKey ||
    apiKey.organization_id !== organizationId ||
    !roles.includes(apiKey.role)
  ) {
    throw new HTTPException(403, {
      message: "Administrator access is required for this organization",
    });
  }

  c.set("actorAgentId", null);
  await next();
}

function throwDatabaseError(error: DatabaseError, fallback: string): never {
  if (error.code === "23505") {
    throw new HTTPException(409, {
      message: "A chatbot flow with this name already exists",
      cause: error,
    });
  }

  if (error.code === "P0002") {
    throw new HTTPException(404, {
      message: error.message ?? fallback,
      cause: error,
    });
  }

  if (["22023", "23503", "23514"].includes(error.code ?? "")) {
    throw new HTTPException(400, {
      message: error.message ?? fallback,
      cause: error,
    });
  }

  throw new HTTPException(500, {
    message: fallback,
    cause: error,
  });
}

function serviceClient(): SupabaseClient<Database> {
  return createUnsecureClient();
}

app.get("/chatbot-management/deployment-accounts", requireMember, async (c) => {
  const organizationId = organizationPayloadSchema.parse({
    organization_id: c.req.query("organization_id"),
  }).organization_id;
  const { data, error } = await serviceClient().from("organizations_addresses")
    .select("address,service,status,extra").eq(
      "organization_id",
      organizationId,
    ).eq("status", "connected")
    .in("service", ["whatsapp", "whatsapp-web"]).order("address");
  if (error) throwDatabaseError(error, "Unable to load chatbot accounts");
  return c.json({
    accounts: (data ?? []).filter((a) =>
      a.service === "whatsapp" ||
      linkedDeviceBotEnabled(organizationId, a.address)
    )
      .map((a) => ({
        address: a.address,
        service: a.service,
        status: a.status,
        phone_number: a.extra && "phone_number" in a.extra &&
            typeof a.extra.phone_number === "string"
          ? a.extra.phone_number
          : null,
      })),
  });
});

app.get("/chatbot-management/builder-options", requireMember, async (c) => {
  const organizationId = c.req.query("organization_id")!;
  const [agents, queues] = await Promise.all([
    serviceClient().from("agents").select("id,name,extra")
      .eq("organization_id", organizationId).eq("ai", false).not(
        "user_id",
        "is",
        null,
      ),
    serviceClient().from("routing_queues").select("id,name")
      .eq("organization_id", organizationId).eq("status", "active"),
  ]);
  if (agents.error || queues.error) {
    throwDatabaseError(
      agents.error ?? queues.error!,
      "Unable to load builder options",
    );
  }
  return c.json({
    agents: agents.data.filter((a) => {
      const invitation =
        (a.extra as { invitation?: { status?: string } } | null)?.invitation;
      return !invitation || invitation.status === "accepted";
    }).map(({ id, name }) => ({ id, name })),
    queues: queues.data,
  });
});

async function unavailableAgentIssues(
  client: SupabaseClient<Database>,
  organizationId: string,
  definition: FlowDefinitionV1,
) {
  const referencedIds = assignedHumanAgentIds(definition);
  if (referencedIds.length === 0) return [];

  const { data, error } = await client
    .from("agents")
    .select("id, user_id, extra")
    .eq("organization_id", organizationId)
    .eq("ai", false)
    .in("id", referencedIds);

  if (error) {
    throwDatabaseError(error, "Unable to validate chatbot handoff agents");
  }

  const availableIds = new Set(
    data.filter((agent) => {
      if (!agent.user_id) return false;
      const extra = agent.extra;
      if (!extra || typeof extra !== "object" || Array.isArray(extra)) {
        return true;
      }
      const invitation = "invitation" in extra ? extra.invitation : undefined;
      return !invitation ||
        typeof invitation !== "object" ||
        Array.isArray(invitation) ||
        invitation.status === "accepted";
    }).map((agent) => agent.id),
  );

  return findUnavailableAgentIssues(definition, availableIds);
}

async function unavailableRoutingQueueIssues(
  client: SupabaseClient<Database>,
  organizationId: string,
  definition: FlowDefinitionV1,
) {
  const referencedIds = routingQueueIds(definition);
  if (referencedIds.length === 0) return [];

  const { data, error } = await client
    .from("routing_queues")
    .select("id")
    .eq("organization_id", organizationId)
    .eq("status", "active")
    .in("id", referencedIds);

  if (error) {
    throwDatabaseError(error, "Unable to validate chatbot routing queues");
  }

  return findUnavailableRoutingQueueIssues(
    definition,
    new Set(data.map((queue) => queue.id)),
  );
}

async function unavailableWebhookCredentialIssues(
  client: SupabaseClient<Database>,
  organizationId: string,
  definition: FlowDefinitionV1,
) {
  const references = [
    ...new Set(
      definition.nodes.flatMap((node) =>
        node.type === "webhook" && node.config.secret_id
          ? [node.config.secret_id]
          : []
      ),
    ),
  ];
  if (references.length === 0) return [];

  const { data, error } = await client
    .from("chatbot_webhook_credentials")
    .select("id")
    .eq("organization_id", organizationId)
    .in("id", references);
  if (error) {
    throwDatabaseError(error, "Unable to validate webhook credentials");
  }

  const available = new Set(data.map((credential) => credential.id));
  return definition.nodes.flatMap((node, index) =>
    node.type === "webhook" &&
      node.config.secret_id &&
      !available.has(node.config.secret_id)
      ? [{
        code: "webhook_credential_unavailable",
        path: ["nodes", index, "data", "config", "secret_id"],
        message: "The selected webhook credential is unavailable",
        node_id: node.id,
        field: "secret_id",
        category: "reference" as const,
      }]
      : []
  );
}

async function externalReferenceIssues(
  client: SupabaseClient<Database>,
  organizationId: string,
  definition: FlowDefinitionV1,
) {
  return [
    ...await unavailableAgentIssues(client, organizationId, definition),
    ...await unavailableRoutingQueueIssues(client, organizationId, definition),
    ...await unavailableWebhookCredentialIssues(
      client,
      organizationId,
      definition,
    ),
  ];
}

function flowId(c: Context<AppEnv>): string {
  const value = c.req.param("flowId");

  if (!value) {
    throw new HTTPException(400, { message: "Missing chatbot flow ID" });
  }

  return z.string().uuid().parse(value);
}

app.post("/chatbot-management/flows", requireAdmin, async (c) => {
  const payload = createFlowPayloadSchema.parse(await c.req.json());
  const { data, error } = await serviceClient().rpc(
    "create_chatbot_flow_draft",
    {
      p_organization_id: payload.organization_id,
      p_name: payload.name,
      ...(c.get("actorAgentId")
        ? { p_created_by: c.get("actorAgentId")! }
        : {}),
    },
  );

  if (error) throwDatabaseError(error, "Unable to create chatbot flow");

  return c.json(data[0], 201);
});

app.get(
  "/chatbot-management/webhook-credentials",
  requireMember,
  async (c) => {
    const organizationId = c.req.query("organization_id")!;
    const { data, error } = await serviceClient()
      .from("chatbot_webhook_credentials")
      .select("id, name, created_at, updated_at")
      .eq("organization_id", organizationId)
      .order("name");
    if (error) {
      throwDatabaseError(error, "Unable to load webhook credentials");
    }
    return c.json({ credentials: data });
  },
);

app.post(
  "/chatbot-management/webhook-credentials",
  requireAdmin,
  async (c) => {
    const payload = createWebhookCredentialPayloadSchema.parse(
      await c.req.json(),
    );
    const { data, error } = await serviceClient().rpc(
      "create_chatbot_webhook_credential",
      {
        p_organization_id: payload.organization_id,
        p_name: payload.name,
        p_headers: payload.headers,
        ...(c.get("actorAgentId")
          ? { p_created_by: c.get("actorAgentId")! }
          : {}),
      },
    );
    if (error) {
      throwDatabaseError(error, "Unable to create webhook credential");
    }
    return c.json({ credential: data[0] }, 201);
  },
);

app.delete(
  "/chatbot-management/webhook-credentials/:credentialId",
  requireAdmin,
  async (c) => {
    const organizationId = organizationPayloadSchema.parse(
      await c.req.json(),
    ).organization_id;
    const credentialId = z.string().uuid().parse(c.req.param("credentialId"));
    const { data, error } = await serviceClient()
      .from("chatbot_webhook_credentials")
      .delete()
      .eq("organization_id", organizationId)
      .eq("id", credentialId)
      .select("id")
      .maybeSingle();
    if (error) {
      throwDatabaseError(error, "Unable to delete webhook credential");
    }
    if (!data) {
      throw new HTTPException(404, {
        message: "Webhook credential not found",
      });
    }
    return c.json({ deleted: true });
  },
);

app.patch("/chatbot-management/flows/:flowId", requireAdmin, async (c) => {
  const payload = renameFlowPayloadSchema.parse(await c.req.json());
  const { data, error } = await serviceClient()
    .from("chatbot_flows")
    .update({ name: payload.name })
    .eq("organization_id", payload.organization_id)
    .eq("id", flowId(c))
    .select("id, name, status, updated_at")
    .maybeSingle();

  if (error) throwDatabaseError(error, "Unable to rename chatbot flow");
  if (!data) {
    throw new HTTPException(404, { message: "Chatbot flow not found" });
  }

  return c.json(data);
});

app.post(
  "/chatbot-management/flows/:flowId/duplicate",
  requireAdmin,
  async (c) => {
    const payload = duplicateFlowPayloadSchema.parse(await c.req.json());
    const { data, error } = await serviceClient().rpc(
      "duplicate_chatbot_flow_draft",
      {
        p_organization_id: payload.organization_id,
        p_source_flow_id: flowId(c),
        p_name: payload.name,
        ...(c.get("actorAgentId")
          ? { p_created_by: c.get("actorAgentId")! }
          : {}),
      },
    );

    if (error) throwDatabaseError(error, "Unable to duplicate chatbot flow");

    return c.json(data[0], 201);
  },
);

app.post(
  "/chatbot-management/flows/:flowId/archive",
  requireAdmin,
  async (c) => {
    const payload = organizationPayloadSchema.parse(await c.req.json());
    const { data, error } = await serviceClient()
      .from("chatbot_flows")
      .update({
        status: "archived",
        archived_at: new Date().toISOString(),
      })
      .eq("organization_id", payload.organization_id)
      .eq("id", flowId(c))
      .select("id, status, archived_at, updated_at")
      .maybeSingle();

    if (error) throwDatabaseError(error, "Unable to archive chatbot flow");
    if (!data) {
      throw new HTTPException(404, { message: "Chatbot flow not found" });
    }

    return c.json(data);
  },
);

app.post(
  "/chatbot-management/flows/:flowId/restore",
  requireAdmin,
  async (c) => {
    const payload = organizationPayloadSchema.parse(await c.req.json());
    const { data, error } = await serviceClient()
      .from("chatbot_flows")
      .update({ status: "active", archived_at: null })
      .eq("organization_id", payload.organization_id)
      .eq("id", flowId(c))
      .select("id, status, archived_at, updated_at")
      .maybeSingle();

    if (error) throwDatabaseError(error, "Unable to restore chatbot flow");
    if (!data) {
      throw new HTTPException(404, { message: "Chatbot flow not found" });
    }

    return c.json(data);
  },
);

app.get(
  "/chatbot-management/flows/:flowId/draft",
  requireMember,
  async (c) => {
    const organizationId = c.req.query("organization_id")!;
    const { data, error } = await serviceClient()
      .from("chatbot_flow_versions")
      .select(
        "id, flow_id, version, status, editor_graph, created_at, updated_at",
      )
      .eq("organization_id", organizationId)
      .eq("flow_id", flowId(c))
      .eq("status", "draft")
      .maybeSingle();

    if (error) throwDatabaseError(error, "Unable to load chatbot draft");
    if (!data) {
      throw new HTTPException(404, { message: "Chatbot draft not found" });
    }

    return c.json(data);
  },
);

app.put(
  "/chatbot-management/flows/:flowId/draft",
  requireAdmin,
  async (c) => {
    const payload = saveDraftPayloadSchema.parse(await c.req.json());
    const client = serviceClient();
    const { data, error } = await client
      .from("chatbot_flow_versions")
      .update({ editor_graph: payload.editor_graph as NonNullable<Json> })
      .eq("organization_id", payload.organization_id)
      .eq("flow_id", flowId(c))
      .eq("id", payload.version_id)
      .eq("status", "draft")
      .eq("updated_at", payload.expected_updated_at)
      .select(
        "id, flow_id, version, status, editor_graph, created_at, updated_at",
      )
      .maybeSingle();

    if (error) throwDatabaseError(error, "Unable to save chatbot draft");
    if (data) return c.json(data);

    const { data: current, error: currentError } = await client
      .from("chatbot_flow_versions")
      .select("id, updated_at")
      .eq("organization_id", payload.organization_id)
      .eq("flow_id", flowId(c))
      .eq("id", payload.version_id)
      .eq("status", "draft")
      .maybeSingle();

    if (currentError) {
      throwDatabaseError(currentError, "Unable to inspect chatbot draft");
    }
    if (!current) {
      throw new HTTPException(404, { message: "Chatbot draft not found" });
    }

    return c.json({
      message: "Chatbot draft has changed since it was loaded",
      current_updated_at: current.updated_at,
    }, 409);
  },
);

app.post(
  "/chatbot-management/flows/:flowId/validate",
  requireMember,
  async (c) => {
    const payload = validateDraftPayloadSchema.parse(await c.req.json());
    const result = compileFlowDefinition(payload.editor_graph);

    if (!result.ok) {
      return c.json({ valid: false, issues: result.issues });
    }

    const issues = await externalReferenceIssues(
      serviceClient(),
      payload.organization_id,
      result.definition,
    );
    return issues.length > 0
      ? c.json({ valid: false, issues })
      : c.json({ valid: true, definition: result.definition });
  },
);

app.post(
  "/chatbot-management/flows/:flowId/simulate",
  requireMember,
  async (c) => {
    const payload = simulateFlowPayloadSchema.parse(await c.req.json());
    const { data: flow, error } = await serviceClient()
      .from("chatbot_flows")
      .select("id")
      .eq("organization_id", payload.organization_id)
      .eq("id", flowId(c))
      .maybeSingle();

    if (error) {
      throwDatabaseError(error, "Unable to verify chatbot flow");
    }
    if (!flow) {
      throw new HTTPException(404, { message: "Chatbot flow not found" });
    }

    const compiled = compileFlowDefinition(payload.editor_graph);
    if (!compiled.ok) {
      return c.json({ valid: false, issues: compiled.issues });
    }
    const agentIssues = await externalReferenceIssues(
      serviceClient(),
      payload.organization_id,
      compiled.definition,
    );
    if (agentIssues.length > 0) {
      return c.json({ valid: false, issues: agentIssues });
    }

    const result = await simulateChatbotFlow(payload.editor_graph, {
      current_node_id: payload.current_node_id,
      variables: payload.variables,
      free_text_input: payload.free_text_input,
      option_input: payload.option_input,
      webhook_mocks: payload.webhook_mocks,
    });

    return c.json(result);
  },
);

app.post(
  "/chatbot-management/flows/:flowId/publish",
  requireAdmin,
  async (c) => {
    const payload = publishDraftPayloadSchema.parse(await c.req.json());
    const client = serviceClient();
    const { data: draft, error: draftError } = await client
      .from("chatbot_flow_versions")
      .select("id, editor_graph, updated_at")
      .eq("organization_id", payload.organization_id)
      .eq("flow_id", flowId(c))
      .eq("id", payload.version_id)
      .eq("status", "draft")
      .maybeSingle();

    if (draftError) {
      throwDatabaseError(draftError, "Unable to load chatbot draft");
    }
    if (!draft) {
      throw new HTTPException(404, { message: "Chatbot draft not found" });
    }
    if (draft.updated_at !== payload.expected_updated_at) {
      return c.json({
        message: "Chatbot draft has changed since it was loaded",
        current_updated_at: draft.updated_at,
      }, 409);
    }

    const compiled = compileFlowDefinition(draft.editor_graph);
    if (!compiled.ok) {
      return c.json({
        message: "Chatbot draft is invalid",
        valid: false,
        issues: compiled.issues,
      }, 422);
    }

    const agentIssues = await externalReferenceIssues(
      client,
      payload.organization_id,
      compiled.definition,
    );
    if (agentIssues.length > 0) {
      return c.json({
        message: "Chatbot draft has unavailable handoff agents",
        valid: false,
        issues: agentIssues,
      }, 422);
    }

    const { data, error } = await client.rpc(
      "publish_chatbot_flow_draft",
      {
        p_organization_id: payload.organization_id,
        p_flow_id: flowId(c),
        p_version_id: payload.version_id,
        p_expected_updated_at: payload.expected_updated_at,
        p_definition: compiled.definition as unknown as Json,
        ...(c.get("actorAgentId")
          ? { p_created_by: c.get("actorAgentId")! }
          : {}),
      },
    );

    if (error) throwDatabaseError(error, "Unable to publish chatbot draft");

    const result = data[0];
    if (!result || result.outcome === "not_found") {
      throw new HTTPException(404, { message: "Chatbot draft not found" });
    }
    if (result.outcome === "conflict") {
      return c.json({
        message: "Chatbot draft has changed since it was loaded",
        current_updated_at: result.draft_updated_at,
      }, 409);
    }

    return c.json({ valid: true, ...result });
  },
);

app.get(
  "/chatbot-management/flows/:flowId/deployments",
  requireMember,
  async (c) => {
    const payload = organizationPayloadSchema.parse({
      organization_id: c.req.query("organization_id"),
    });
    const { data, error } = await serviceClient()
      .from("chatbot_flow_deployments")
      .select()
      .eq("organization_id", payload.organization_id)
      .eq("flow_id", flowId(c))
      .order("organization_address");

    if (error) {
      throwDatabaseError(error, "Unable to load chatbot deployments");
    }

    return c.json({ deployments: data });
  },
);

app.put(
  "/chatbot-management/flows/:flowId/deployment",
  requireAdmin,
  async (c) => {
    const payload = activateDeploymentPayloadSchema.parse(await c.req.json());
    const client = serviceClient();
    if (payload.engine === "node") {
      let connection;
      try {
        connection = nodeBridgeConnection(
          payload.organization_id,
          payload.organization_address,
        );
      } catch (error) {
        throw new HTTPException(409, { message: (error as Error).message });
      }
      const { data: version, error: versionError } = await client.from(
        "chatbot_flow_versions",
      )
        .select("definition").eq("organization_id", payload.organization_id).eq(
          "flow_id",
          flowId(c),
        )
        .eq("id", payload.version_id).eq("status", "published").single();
      if (versionError || !version) {
        throw new HTTPException(404, {
          message: "Published flow version not found",
        });
      }
      const definition = version.definition as unknown as FlowDefinitionV1;
      if (payload.organization_address.startsWith("whatsapp-web:")) {
        if (
          !linkedDeviceBotEnabled(
            payload.organization_id,
            payload.organization_address,
          )
        ) {
          throw new HTTPException(403, {
            message: "WhatsApp Web chatbot is not enabled for this account",
          });
        }
        const issues = linkedDeviceCapabilityIssues(definition);
        if (issues.length) {
          return c.json(
            { message: "Unsupported WhatsApp Web flow", issues },
            422,
          );
        }
        const capabilityResponse = await nodeBridgeRequest(
          connection,
          "bridge/capabilities",
        );
        const capabilityBody = capabilityResponse.ok
          ? await capabilityResponse.json()
          : null;
        if (
          !capabilityBody?.capabilities?.includes("openbsp-whatsapp-web-v1")
        ) {
          throw new HTTPException(409, {
            message:
              "Linked-device chatbot support is not ready on this isolated Node tenant",
          });
        }
        const { error: configureError } = await client.rpc(
          "configure_whatsapp_web_bot",
          {
            p_organization_id: payload.organization_id,
            p_address: payload.organization_address,
            p_node_company_id: connection.company_id,
            p_enabled: true,
            p_request_id: payload.request_id ?? crypto.randomUUID(),
          },
        );
        if (configureError) {
          throwDatabaseError(
            configureError,
            "Unable to configure QR chatbot binding",
          );
        }
      }
      const keys: Record<string, Record<string, string>> = {};
      for (const node of definition.nodes) {
        if (node.type !== "webhook" || !node.config.secret_id) continue;
        const credentialId = node.config.secret_id;
        const { data: headers, error: credentialError } = await client.rpc(
          "resolve_chatbot_webhook_credential",
          {
            p_organization_id: payload.organization_id,
            p_credential_id: credentialId,
          },
        );
        if (credentialError || !headers || typeof headers !== "object") {
          throw new HTTPException(422, {
            message: "Protected webhook credential unavailable",
          });
        }
        keys[credentialId] = {};
        for (const header of Object.keys(headers)) {
          keys[credentialId][header] = `OPENBSP_${
            credentialId.replaceAll("-", "").toUpperCase()
          }_${
            (await nodeBridgePhaseId(credentialId, header)).slice(0, 8)
              .toUpperCase()
          }`;
        }
      }
      let graph;
      try {
        graph = translatePublishedDefinition(definition, keys);
      } catch (error) {
        throw new HTTPException(422, { message: (error as Error).message });
      }
      const { data: operation, error: enqueueError } = await client.rpc(
        "enqueue_node_chatbot_operation",
        {
          p_organization_id: payload.organization_id,
          p_address: payload.organization_address,
          p_company_id: connection.company_id,
          p_request_id: payload.request_id ?? crypto.randomUUID(),
          p_action: "activate",
          p_payload: {
            source_flow_id: flowId(c),
            source_version_id: payload.version_id,
            graph,
            definition_hash: await bridgeDefinitionHash(graph),
            credential_keys: keys,
          } as unknown as Json,
        },
      );
      if (enqueueError) {
        throwDatabaseError(enqueueError, "Unable to queue Node activation");
      }
      const result = await processNodeBridgeOperation(operation.request_id);
      return c.json({
        node_bridge: {
          request_id: result.request_id,
          status: result.status,
          phase: result.phase,
          last_error: result.last_error,
        },
      }, result.status === "succeeded" ? 200 : 202);
    }
    const { data: bridge, error: bridgeError } = await client.from(
      "chatbot_node_bridges",
    ).select("engine")
      .eq("organization_id", payload.organization_id).eq(
        "organization_address",
        payload.organization_address,
      ).maybeSingle();
    if (bridgeError) {
      throwDatabaseError(bridgeError, "Unable to resolve execution engine");
    }
    if (bridge && !["native", "disabled"].includes(bridge.engine)) {
      throw new HTTPException(409, {
        message:
          "Deactivate Node and reconcile its acknowledgment before activating native execution",
      });
    }
    if (bridge?.engine === "disabled") {
      const { error: resetError } = await client.from("chatbot_node_bridges")
        .update({ engine: "native", sync_status: "disabled" })
        .eq("organization_id", payload.organization_id).eq(
          "organization_address",
          payload.organization_address,
        ).eq("engine", "disabled");
      if (resetError) {
        throwDatabaseError(resetError, "Unable to select native execution");
      }
    }
    const { data: runtimeAgentId, error: runtimeAgentError } = await client.rpc(
      "ensure_chatbot_runtime_agent",
      { p_organization_id: payload.organization_id },
    );

    if (runtimeAgentError || !runtimeAgentId) {
      throwDatabaseError(
        runtimeAgentError ?? {},
        "Unable to resolve chatbot runtime identity",
      );
    }

    const activatedAt = new Date().toISOString();
    const { data, error } = await client
      .from("chatbot_flow_deployments")
      .upsert({
        organization_id: payload.organization_id,
        organization_address: payload.organization_address,
        flow_id: flowId(c),
        flow_version_id: payload.version_id,
        agent_id: runtimeAgentId,
        activated_by: c.get("actorAgentId"),
        activated_at: activatedAt,
      }, { onConflict: "organization_id,organization_address" })
      .select()
      .single();

    if (error) {
      throwDatabaseError(error, "Unable to activate chatbot deployment");
    }

    return c.json({ deployment: data });
  },
);

app.delete(
  "/chatbot-management/flows/:flowId/deployment",
  requireAdmin,
  async (c) => {
    const payload = deploymentPayloadSchema.parse(await c.req.json());
    const client = serviceClient();
    const { data: bridge } = await client.from("chatbot_node_bridges").select(
      "engine, flow_id",
    )
      .eq("organization_id", payload.organization_id).eq(
        "organization_address",
        payload.organization_address,
      ).maybeSingle();
    if (bridge && bridge.engine !== "native") {
      if (bridge.flow_id !== flowId(c)) {
        throw new HTTPException(409, {
          message: "Another Node flow controls this number",
        });
      }
      const connection = nodeBridgeConnection(
        payload.organization_id,
        payload.organization_address,
      );
      const { data: operation, error: enqueueError } = await client.rpc(
        "enqueue_node_chatbot_operation",
        {
          p_organization_id: payload.organization_id,
          p_address: payload.organization_address,
          p_company_id: connection.company_id,
          p_request_id: crypto.randomUUID(),
          p_action: "deactivate",
          p_payload: {},
        },
      );
      if (enqueueError) {
        throwDatabaseError(enqueueError, "Unable to queue Node deactivation");
      }
      const result = await processNodeBridgeOperation(operation.request_id);
      return c.json({
        deactivated: result.status === "succeeded",
        node_bridge: { request_id: result.request_id, status: result.status },
      }, result.status === "succeeded" ? 200 : 202);
    }
    const { data, error } = await serviceClient()
      .from("chatbot_flow_deployments")
      .delete()
      .eq("organization_id", payload.organization_id)
      .eq("organization_address", payload.organization_address)
      .eq("flow_id", flowId(c))
      .select("organization_address")
      .maybeSingle();

    if (error) {
      throwDatabaseError(error, "Unable to deactivate chatbot deployment");
    }
    if (!data) {
      throw new HTTPException(404, {
        message: "Chatbot deployment not found",
      });
    }

    return c.json({ deactivated: true });
  },
);

app.get(
  "/chatbot-management/flows/:flowId/node-bridges",
  requireMember,
  async (c) => {
    const organizationId = z.uuid().parse(c.req.query("organization_id"));
    const { data, error } = await serviceClient().from("chatbot_node_bridges")
      .select()
      .eq("organization_id", organizationId).eq("flow_id", flowId(c));
    if (error) {
      throwDatabaseError(
        error,
        "Unable to load Node synchronization status",
      );
    }
    return c.json({ bridges: data });
  },
);

app.post(
  "/chatbot-management/flows/:flowId/node-bridge/retry",
  requireAdmin,
  async (c) => {
    const payload = z.object({
      organization_id: z.uuid(),
      request_id: z.uuid(),
    }).parse(await c.req.json());
    const client = serviceClient();
    const { data: operation, error } = await client.from(
      "chatbot_node_operations",
    ).select()
      .eq("organization_id", payload.organization_id).eq(
        "request_id",
        payload.request_id,
      ).single();
    if (error || !operation) {
      throw new HTTPException(404, {
        message: "Bridge operation not found",
      });
    }
    const { data: binding } = await client.from("chatbot_node_bridges").select(
      "flow_id, request_id",
    )
      .eq("organization_id", payload.organization_id).eq(
        "organization_address",
        operation.organization_address,
      ).single();
    if (
      binding?.flow_id !== flowId(c) ||
      binding.request_id !== operation.request_id
    ) {
      throw new HTTPException(409, {
        message: "Operation is no longer selected for this flow/number",
      });
    }
    if (operation.status === "failed") {
      const { error: retryError } = await client.from("chatbot_node_operations")
        .update({ status: "reconciling", attempts: 0, next_attempt_at: null })
        .eq("request_id", operation.request_id).eq("status", "failed");
      if (retryError) {
        throwDatabaseError(
          retryError,
          "Unable to retry Node synchronization",
        );
      }
    }
    const result = await processNodeBridgeOperation(operation.request_id);
    return c.json({
      request_id: result.request_id,
      status: result.status,
      last_error: result.last_error,
    });
  },
);

app.get(
  "/chatbot-management/conversations/:conversationId/lifecycle",
  (c, next) =>
    authorizeOrganization(c, next, ["owner", "admin", "supervisor", "agent"]),
  async (c) => {
    const organizationId = z.uuid().parse(c.req.query("organization_id"));
    const conversationId = z.uuid().parse(c.req.param("conversationId"));
    const { data: visible } = await c.get("supabase").from("conversations")
      .select(
        "id,assigned_agent_id,status,routing_queue_id,contact_address,organization_address",
      )
      .eq("organization_id", organizationId).eq("id", conversationId)
      .maybeSingle();
    if (!visible || !c.get("user")) {
      throw new HTTPException(403, {
        message: "Conversation is not accessible",
      });
    }
    if (
      !conversationLifecycleEnabled(
        organizationId,
        visible.organization_address ?? undefined,
      )
    ) return c.json({ enabled: false });
    let { data: mapping } = await serviceClient().from(
      "chatbot_node_conversations",
    ).select()
      .eq("organization_id", organizationId).eq(
        "conversation_id",
        conversationId,
      ).maybeSingle();
    if (!mapping) {
      const { data: bridge } = await serviceClient().from(
        "chatbot_node_bridges",
      )
        .select("engine").eq("organization_id", organizationId)
        .eq("organization_address", visible.organization_address!)
        .maybeSingle();
      return c.json({
        enabled: false,
        awaiting_mapping: bridge?.engine === "node",
      });
    }
    const refresh = c.req.query("refresh") === "1";
    const currentMapping = mapping;
    // Routine reads render local state without waiting for Node. Explicit
    // action preflight requests fresh confirmation before reserving an operation.
    if (
      refresh || !mapping.last_synced_at ||
      Date.now() - Date.parse(mapping.last_synced_at) > 20_000
    ) {
      const reconcile = async () => {
        try {
          const remote = await nodeBridgeRequest(
            nodeBridgeConnection(
              organizationId,
              currentMapping.organization_address,
            ),
            `bridge/conversations/${currentMapping.node_conversation_id}`,
          );
          if (!remote.ok) throw new Error("Node lifecycle unavailable");
          const snapshot = (await remote.json()).data;
          if (
            !snapshot || !/^\d+$/.test(snapshot.revision) ||
            !snapshot.last_inbound_wamid
          ) throw new Error("Invalid Node lifecycle snapshot");
          const { error } = await serviceClient().rpc(
            "apply_node_conversation_lifecycle",
            {
              p_organization_id: organizationId,
              p_address: currentMapping.organization_address,
              p_node_conversation_id: currentMapping.node_conversation_id,
              p_recipient: visible.contact_address!,
              p_revision: snapshot.revision,
              p_state: snapshot.state,
              p_last_inbound_wamid: snapshot.last_inbound_wamid,
              p_source_wamid: snapshot.last_inbound_wamid,
              p_support_request: snapshot.support_request,
            },
          );
          if (error) throw new Error("Unable to synchronize lifecycle");
          const { error: syncError } = await serviceClient().from(
            "chatbot_node_conversations",
          ).update({
            last_synced_at: new Date().toISOString(),
          })
            .eq("organization_id", organizationId).eq(
              "conversation_id",
              conversationId,
            ).eq("ownership_revision", snapshot.revision);
          if (syncError) {
            throw new Error("Unable to confirm lifecycle freshness");
          }
        } catch {
          if (refresh) {
            throw new HTTPException(503, {
              message:
                "Conversation state is synchronizing. Please try again shortly.",
            });
          }
        }
      };
      if (refresh) {
        await reconcile();
        const { data: updated, error } = await serviceClient().from(
          "chatbot_node_conversations",
        )
          .select().eq("organization_id", organizationId).eq(
            "conversation_id",
            conversationId,
          ).maybeSingle();
        if (error || !updated) {
          throw new HTTPException(503, {
            message: "Unable to refresh conversation state",
          });
        }
        mapping = updated;
      } else EdgeRuntime.waitUntil(reconcile());
    }
    const confirmed = lifecycleFresh(mapping.last_synced_at);
    const supportRequest =
      supportRequestSchema.safeParse(mapping.support_request).data;
    const takeoverSyncPending = !confirmed || !mapping.lifecycle_enabled;
    const { data: actor } = await c.get("supabase").from("agents").select(
      "extra",
    )
      .eq("id", c.get("actorAgentId")!).single();
    const role = (actor?.extra as Record<string, unknown> | null)?.role;
    const manager = ["owner", "admin", "supervisor"].includes(String(role));
    const { data: queueMember } = visible.routing_queue_id
      ? await serviceClient().from("routing_queue_members")
        .select("agent_id").eq("organization_id", organizationId).eq(
          "routing_queue_id",
          visible.routing_queue_id,
        )
        .eq("agent_id", c.get("actorAgentId")!).maybeSingle()
      : { data: null };
    const { data: lastOperation } = await serviceClient().from(
      "chatbot_node_operations",
    ).select("request_id,status,last_error,action,payload")
      .eq("organization_id", organizationId).eq(
        "conversation_id",
        conversationId,
      ).order("created_at", { ascending: false }).limit(1).maybeSingle();
    const operation = lastOperation
      ? {
        request_id: lastOperation.request_id,
        status: lastOperation.status,
        last_error: lastOperation.last_error,
        action: lastOperation.action,
        expected_revision:
          (lastOperation.payload as Record<string, unknown>).expected_revision,
        observed_last_inbound_wamid:
          (lastOperation.payload as Record<string, unknown>)
            .observed_last_inbound_wamid,
        actor_is_current:
          (lastOperation.payload as Record<string, unknown>).actor_agent_id ===
            c.get("actorAgentId"),
      }
      : null;
    return c.json({
      enabled: mapping.lifecycle_enabled,
      conversation_id: mapping.node_conversation_id,
      state: mapping.state,
      human_owned: mapping.human_owned,
      lifecycle_enabled: mapping.lifecycle_enabled,
      episode_enabled: mapping.episode_number !== null,
      revision: mapping.ownership_revision,
      last_inbound_wamid: mapping.last_inbound_wamid,
      support_request: supportRequest,
      last_synced_at: mapping.last_synced_at,
      sync_pending: !confirmed,
      pending_request_id: mapping.pending_request_id,
      takeover_enabled: explicitTakeoverEnabled(
        organizationId,
        visible.organization_address ?? undefined,
      ),
      takeover_sync_pending: takeoverSyncPending,
      can_takeover: explicitTakeoverEnabled(
        organizationId,
        visible.organization_address ?? undefined,
      ) &&
        confirmed &&
        !takeoverSyncPending &&
        supportRequest?.status === "waiting" &&
        (manager ||
          (visible.assigned_agent_id
            ? visible.assigned_agent_id === c.get("actorAgentId")
            : Boolean(queueMember) ||
              (supportRequest?.target && "agent_id" in supportRequest.target &&
                supportRequest.target.agent_id === c.get("actorAgentId")))),
      can_resolve: confirmed &&
        (manager || visible.assigned_agent_id === c.get("actorAgentId")),
      can_resume: confirmed && manager,
      operation,
    });
  },
);

app.post(
  "/chatbot-management/conversations/:conversationId/takeover",
  (c, next) =>
    authorizeOrganization(c, next, ["owner", "admin", "supervisor", "agent"]),
  (c) => executeConversationAction(c, "takeover"),
);

app.post(
  "/chatbot-management/conversations/:conversationId/resolve-and-close",
  (c, next) =>
    authorizeOrganization(c, next, ["owner", "admin", "supervisor", "agent"]),
  (c) => executeConversationAction(c, "resolve-and-close"),
);

async function executeConversationAction(
  c: Context<AppEnv>,
  action: "resolve-and-close" | "resume" | "takeover",
) {
  const payload = z.object({
    organization_id: z.uuid(),
    request_id: z.uuid(),
    observed_last_inbound_wamid: z.string().max(512).regex(
      /^(?:wamid\.|wmw\.[1-9][0-9]{7,14}\.).+/,
    ),
    expected_revision: z.string().regex(/^\d+$/),
  }).strict().parse(await c.req.json());
  const conversationId = z.uuid().parse(c.req.param("conversationId"));
  const { data: visible } = await c.get("supabase").from("conversations")
    .select("organization_address")
    .eq("organization_id", payload.organization_id).eq("id", conversationId)
    .maybeSingle();
  if (
    !c.get("user") || !visible ||
    !conversationLifecycleEnabled(
      payload.organization_id,
      visible.organization_address ?? undefined,
    ) ||
    (action === "takeover" &&
      !explicitTakeoverEnabled(
        payload.organization_id,
        visible.organization_address ?? undefined,
      ))
  ) {
    throw new HTTPException(403, {
      message: "Conversation lifecycle action is unavailable",
    });
  }
  const { data: operation, error } = await c.get("supabase").rpc(
    "begin_node_conversation_operation",
    {
      p_organization_id: payload.organization_id,
      p_conversation_id: conversationId,
      p_request_id: payload.request_id,
      p_action: action,
      p_observed_last_inbound_wamid: payload.observed_last_inbound_wamid,
      p_expected_revision: payload.expected_revision,
    },
  );
  if (error) {
    throw new HTTPException(error.code === "42501" ? 403 : 409, {
      message: error.message,
      cause: { code: conversationReservationError(error.message) },
    });
  }
  // begin_node_conversation_operation atomically reclaims a failed request,
  // including current ownership, pending-send and observed-message checks.
  const result = await processNodeBridgeOperation(operation.request_id);
  return c.json({
    request_id: result.request_id,
    status: result.status,
    last_error: result.last_error,
  });
}

app.post(
  "/chatbot-management/conversations/:conversationId/resume",
  (c, next) => authorizeOrganization(c, next, ["owner", "admin", "supervisor"]),
  async (c) => {
    const requestedOrganization = z.uuid().parse(
      (await c.req.raw.clone().json()).organization_id,
    );
    const { data: route } = await c.get("supabase").from("conversations")
      .select("organization_address")
      .eq("organization_id", requestedOrganization).eq(
        "id",
        z.uuid().parse(c.req.param("conversationId")),
      ).maybeSingle();
    if (
      conversationLifecycleEnabled(
        requestedOrganization,
        route?.organization_address ?? undefined,
      )
    ) {
      return executeConversationAction(c, "resume");
    }
    const payload = z.object({
      organization_id: z.uuid(),
      request_id: z.uuid().optional(),
    }).parse(await c.req.json());
    const conversationId = z.uuid().parse(c.req.param("conversationId"));
    const client = serviceClient();
    // User-bound RLS checks conversation visibility, including routing-queue roles.
    if (c.get("user")) {
      const { data: visible, error } = await c.get("supabase").from(
        "conversations",
      ).select("id")
        .eq("organization_id", payload.organization_id).eq("id", conversationId)
        .maybeSingle();
      if (error || !visible) {
        throw new HTTPException(403, {
          message: "Conversation is not accessible",
        });
      }
    }
    const { data: mapping, error: mappingError } = await client.from(
      "chatbot_node_conversations",
    ).select()
      .eq("organization_id", payload.organization_id).eq(
        "conversation_id",
        conversationId,
      ).eq("human_owned", true).single();
    if (mappingError || !mapping) {
      throw new HTTPException(409, {
        message: "Conversation is not paused in Node",
      });
    }
    const connection = nodeBridgeConnection(
      payload.organization_id,
      mapping.organization_address,
    );
    const { data: operation, error } = await client.rpc(
      "enqueue_node_chatbot_operation",
      {
        p_organization_id: payload.organization_id,
        p_address: mapping.organization_address,
        p_company_id: connection.company_id,
        p_request_id: payload.request_id ?? crypto.randomUUID(),
        p_action: "resume",
        p_payload: { node_conversation_id: mapping.node_conversation_id },
      },
    );
    if (error) throwDatabaseError(error, "Unable to queue explicit resume");
    if (operation.status === "failed") {
      const { error: retryError } = await client.from("chatbot_node_operations")
        .update({ status: "reconciling", attempts: 0, next_attempt_at: null })
        .eq("request_id", operation.request_id).eq("status", "failed");
      if (retryError) {
        throwDatabaseError(retryError, "Unable to retry explicit resume");
      }
    }
    const result = await processNodeBridgeOperation(operation.request_id);
    return c.json({ request_id: result.request_id, status: result.status });
  },
);

Deno.serve(app.fetch);
