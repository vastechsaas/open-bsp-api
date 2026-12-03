import type {
  AIAgentExtra,
  OrganizationExtra,
} from "../_shared/types/extra_types.ts";

export function agentBehavior(
  value: unknown,
  org: OrganizationExtra | null | undefined,
) {
  const agent = value && typeof value === "object"
    ? value as AIAgentExtra
    : undefined;
  const requested = agent?.response_delay_seconds ??
    org?.response_delay_seconds ?? 3;
  return {
    delay: Number.isFinite(requested)
      ? Math.max(
        0,
        agent?.response_delay_seconds === undefined
          ? requested
          : Math.min(30, requested),
      )
      : 3,
    welcome: agent?.welcome_message ?? org?.welcome_message,
  };
}

export function selectNativeAgent<
  T extends { id: string; ai: boolean; created_at: string; extra: unknown },
>(agents: T[], service: string, preferred?: string) {
  const candidates = agents.filter((a) =>
    a.ai && (a.extra as { kind?: string } | null)?.kind !== "external_chatbot"
  );
  const active = (a: T) =>
    (a.extra as AIAgentExtra | null)?.mode !== "inactive";
  return candidates.find((a) =>
    a.id === preferred && (service === "local" || active(a))
  ) ?? candidates.filter(active).sort((a, b) =>
    +new Date(a.created_at) - +new Date(b.created_at)
  ).at(0);
}
