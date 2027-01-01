import { issue, verify } from "../_shared/template-token.ts";
import { decodeJwt, SignJWT } from "npm:jose@6.1.3";
Deno.test("template tokens expire after 300 seconds and reject wrong issuers, signatures, audiences and expired tokens", async () => {
  const key = crypto.getRandomValues(new Uint8Array(32));
  const token = await issue(key, "test", "pos", "shop", "rev");
  const p = decodeJwt(token);
  if (
    (await verify(key, "test", token)).org !== "shop" || !p.exp || !p.iat ||
    p.exp - p.iat !== 300
  ) throw Error("profile");
  const sign = (claims: typeof p) =>
    new SignJWT(claims).setProtectedHeader({ alg: "HS256", typ: "at+jwt" })
      .sign(key);
  const wrong = await sign({ ...p, aud: "other" });
  const expired = await sign({ ...p, iat: p.iat - 400, exp: p.exp - 400 });
  const checks = await Promise.allSettled([
    verify(key, "other", token),
    verify(new Uint8Array(32), "test", token),
    verify(key, "test", wrong),
    verify(
      key,
      "test",
      expired,
    ),
  ]);
  if (checks.some((c) => c.status !== "rejected")) {
    throw Error("accepted invalid JWT");
  }
});
