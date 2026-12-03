/** A failed MCP server must not abort a turn or reconnect on every iteration. */
export async function initializeMcpServers<
  T extends { label: string },
  S extends { label: string },
>(
  tools: T[],
  servers: Map<string, S>,
  unavailable: Set<string>,
  initialize: (tool: T) => Promise<S>,
) {
  const pending = tools.filter((t) =>
    !servers.has(t.label) && !unavailable.has(t.label)
  );
  const results = await Promise.allSettled(pending.map(initialize));
  const failed: string[] = [];
  results.forEach((result, index) => {
    if (result.status === "fulfilled") {
      servers.set(result.value.label, result.value);
    } else {
      unavailable.add(pending[index].label);
      failed.push(pending[index].label);
    }
  });
  return failed;
}
