import { jwtVerify, SignJWT } from "npm:jose@6.1.3";
const aud = "social-connect-template-api";
const scope = "templates:send";
export async function issue(
  key: Uint8Array,
  issuer: string,
  client: string,
  org: string,
  version: string,
) {
  const now = Math.floor(Date.now() / 1000);
  return await new SignJWT({
    client_id: client,
    organization_id: org,
    version,
    scope,
  })
    .setProtectedHeader({ alg: "HS256", typ: "at+jwt" }).setIssuer(issuer)
    .setAudience(aud).setSubject(client).setIssuedAt(now).setExpirationTime(
      now + 300,
    ).setJti(crypto.randomUUID()).sign(key);
}
export async function verify(key: Uint8Array, issuer: string, token: string) {
  const { payload: p } = await jwtVerify(token, key, {
    algorithms: ["HS256"],
    issuer,
    audience: aud,
    typ: "at+jwt",
    maxTokenAge: 300,
    requiredClaims: ["exp", "iat", "sub", "jti"],
  });
  if (
    !p.sub || p.client_id !== p.sub || typeof p.organization_id !== "string" ||
    typeof p.version !== "string" || p.aud !== aud || p.scope !== scope ||
    !p.exp || !p.iat || p.exp - p.iat !== 300
  ) throw Error("invalid_token");
  return { client: p.sub, org: p.organization_id, version: p.version };
}
