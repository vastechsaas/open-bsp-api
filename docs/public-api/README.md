# Social Connect Developer API

**Integration preview.** Live dispatch is disabled. These examples use fictional
data. The [OpenAPI 3.1 reference](openapi.json) uses a non-routable placeholder.
Use an approved mock base URL for this walkthrough. No public sandbox or
customer-facing delivery webhook is available in this preview.

## Send an order-ready notification from your POS

When order 101 becomes ready, your POS backend submits an approved WhatsApp
template. Save the returned tracking ID against the order. If the connection
drops, retry the **same event ID and content**, not a new order notification.

Before integration, ask your organization owner to enable Developer API access
and provision a client, approved sender and template, matching language, limits
and credits. Verify that recipient consent is recorded for that sender and
template. Supplying consent in the request does not establish permission.

### 1. Authenticate from your backend

Set `API_BASE` to your approved mock base including the API prefix, without a
trailing slash. The examples use Bash, curl and jq. Inject dummy credentials for
mocks. Never use merchant secrets in a browser, mobile app or public demo.

```bash
TOKEN=$(curl -fsS "$API_BASE/template-auth/token" \
  --data-urlencode grant_type=client_credentials \
  --data-urlencode "client_id=$CLIENT_ID" \
  --data-urlencode "client_secret=$CLIENT_SECRET" | jq -er .access_token)
```

Cache the token on your server for less than 300 seconds. Request another before
expiry; there is no refresh token. After a secret rotation, replace the stored
secret and discard cached tokens. Do not log credentials or tokens.

### 2. Verify access without sending

```bash
curl -fsS -X POST "$API_BASE/template-auth/verify" \
  -H "Authorization: Bearer $TOKEN"
```

Check the returned client ID, organization ID and `templates:send` scope. Stop
if the organization is not the intended merchant.

### 3. Prepare a template request

Save this example as `message.json`. The sender is a WhatsApp phone number
**ID**, not the visible phone number. Use the Social Connect template UUID. Use
the exact approved language and supply every numbered body field as a string.
Use an empty object for a body without variables.

```json
{
  "event_id": "order-101-ready",
  "sender": "109000001",
  "template_id": "00000000-0000-4000-8000-000000000101",
  "language": "en",
  "recipient": "+12025550101",
  "variables": {
    "1": "101"
  }
}
```

```bash
curl -sS -i "$API_BASE/template-dispatch/messages" \
  -H "Authorization: Bearer $TOKEN" \
  -H 'Content-Type: application/json' --data-binary @message.json
```

Example response (HTTP 202):

```json
{ "tracking_id": "00000000-0000-4000-8000-000000000202", "status": "queued" }
```

**202 does not mean delivered.** A retry can return the original tracking ID and
its latest status. Check request logs in Developer API for follow-up. Queued,
held, accepted and uncertain messages do not prove delivery. Admission reserves
one credit. A delivery or read receipt settles it once; confirmed failure
releases it. Uncertain sends stay reserved for review. Refunds do not reset
daily or monthly admission counts.

## Media and buttons

For a different approved template with an image header, one body field, a
dynamic website button and a quick reply, use this request shape:

```json
{
  "event_id": "sale-2027-101",
  "sender": "109000001",
  "template_id": "00000000-0000-4000-8000-000000000102",
  "language": "en",
  "recipient": "+12025550101",
  "variables": {
    "1": "101"
  },
  "header": {
    "type": "image",
    "id": "123456789"
  },
  "buttons": {
    "0": {
      "type": "url",
      "suffix": "offer-101"
    },
    "1": {
      "type": "quick_reply",
      "payload": "details"
    }
  }
}
```

- Provide either a sender-owned Meta media ID or a public HTTPS link on an
  approved host. For links, the server must return the MIME type and length on
  HEAD without redirects. Avoid private data and secrets in URLs.
- Use JPEG/PNG up to 5 MiB, MP4 up to 16 MiB or PDF up to 100 MiB.
- Button keys are zero-based positions on the approved template. Omit static
  buttons. Send only the URL suffix and the quick reply payload, not a new
  destination or button label. Carousels and free text are unsupported.

## Recover from errors

| HTTP                   | Action                                                                                                                       |
| ---------------------- | ---------------------------------------------------------------------------------------------------------------------------- |
| 400, 413, 415          | Check template fields, media, content type and request size. Token forms allow 512 bytes; message bodies allow 20,000 bytes. |
| 401                    | Obtain a fresh token once. If rejected again, check client credentials and access.                                           |
| 402                    | Ask your organization owner to check available credits.                                                                      |
| 403                    | Check sender and template permissions and recorded consent.                                                                  |
| 404                    | Check the path and whether dispatch is enabled.                                                                              |
| 409                    | That organization already used the event ID with different content. Reconcile the original event before proceeding.          |
| 429                    | Respect Retry-After when present. For daily or monthly caps, wait for reset or request a limit change.                       |
| 503 or network timeout | Retry with bounded backoff and the original event ID and content. Never generate a new ID just to retry.                     |
