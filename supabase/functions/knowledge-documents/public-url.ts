export function publicDocumentUrl(signed: string) {
  const base = Deno.env.get("KNOWLEDGE_DOCUMENTS_PUBLIC_URL") ||
    Deno.env.get("SUPABASE_PUBLIC_URL") || Deno.env.get("API_EXTERNAL_URL") ||
    Deno.env.get("SUPABASE_URL");
  if (!base) throw Error("public_url_required");
  const target = new URL(base);
  if (
    target.username || target.password || target.search || target.hash ||
    (target.protocol !== "https:" &&
      !(target.protocol === "http:" &&
        ["127.0.0.1", "localhost", "[::1]"].includes(target.hostname)))
  ) throw Error("public_url_required");
  const source = new URL(signed);
  if (
    !source.pathname.startsWith("/storage/v1/object/sign/knowledge-documents/")
  ) throw Error("invalid_download_path");
  return new URL(source.pathname + source.search, target.origin).toString();
}
