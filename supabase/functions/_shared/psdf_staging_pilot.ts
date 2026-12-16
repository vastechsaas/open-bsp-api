// Deliberately scoped to the approved PSDF staging callback, not the shared app.
export function isPsdfStagingPilot(
  url: URL,
  env = (name: string) => Deno.env.get(name),
) {
  return env("SUPABASE_URL") === "https://acifbsuxmpdtlhbsvhlj.supabase.co" &&
    url.searchParams.get("pilot") === "psdf" &&
    url.searchParams.get("app_id") === "880608254784464";
}
