# Orchestrator Lambda — API Contract

**Purpose.** When a compliance officer clicks **"Run scan now"** in the React dashboard, the request travels dashboard → Hui's API Gateway (with Cognito JWT auth) → Claire's orchestrator Lambda → Claire's scanner ALB → ECS Fargate scanner → audit record to S3. This doc fixes the shape of the event the orchestrator will receive and the response the dashboard expects back, so the two slices can be built against the same contract without a sync meeting every time something changes.

Owner: Hui (API Gateway + dashboard request shape) + Claire (orchestrator Lambda implementation).

---

## 1. The new route (Hui wires this in `infra/dashboard/apigateway.tf`)

```
POST /scans/run
```

- **Auth:** Cognito JWT authorizer (same as `/scans`). Reviewer group can only `GET`; operator / admin groups can `POST /scans/run`. The authorizer accepts any signed-in user; group enforcement is done inside the orchestrator (see §4).
- **Integration:** AWS_PROXY to Claire's orchestrator Lambda.
- **CORS:** same as existing routes — allow `http://localhost:5173`, `Authorization`, `Content-Type`.

---

## 2. Dashboard → API Gateway request body

The React dashboard sends one of these two shapes depending on the engine:

**SAST — scan a code snippet**
```json
{
  "engine": "sast",
  "code": "const apiKey = 'sk_live_abcdef12345...';",
  "filename": "example.js"
}
```

**Pentest — probe a running HTTP target**
```json
{
  "engine": "pentest",
  "targetUrl": "http://main-xyz.us-east-1.elb.amazonaws.com:8080"
}
```

Validation rules the orchestrator should enforce (returning 400 if violated):

| Field | Required when | Notes |
|---|---|---|
| `engine` | always | must be `"sast"` or `"pentest"` |
| `code` | engine=sast | at least one of `code` or `filename` (filename-only is reserved for future "scan a file on disk" flows) |
| `filename` | engine=sast | optional; defaults to `"untitled.js"` |
| `targetUrl` | engine=pentest | must parse as a valid URL |

---

## 3. What Claire's orchestrator Lambda receives

API Gateway sends an **HTTP API v2 event**. The handler signature is `async (event) => { ... }`. Example event the Lambda will see when a reviewer clicks "Run scan" on a SAST scan:

```json
{
  "version": "2.0",
  "routeKey": "POST /scans/run",
  "rawPath": "/scans/run",
  "rawQueryString": "",
  "headers": {
    "authorization": "Bearer eyJhbGciOiJSUzI1NiIsImtpZCI6...",
    "content-type": "application/json",
    "origin": "http://localhost:5173"
  },
  "requestContext": {
    "accountId": "123456789012",
    "apiId": "abc123xyz",
    "authorizer": {
      "jwt": {
        "claims": {
          "sub": "a1b2c3d4-5678-...",
          "email": "demo@example.com",
          "email_verified": "true",
          "cognito:username": "demo@example.com",
          "cognito:groups": "operator",
          "iss": "https://cognito-idp.us-east-1.amazonaws.com/us-east-1_xxxxxxxxx",
          "aud": "the-app-client-id",
          "token_use": "id",
          "exp": "1764345678",
          "iat": "1764342078"
        },
        "scopes": null
      }
    },
    "domainName": "abc123xyz.execute-api.us-east-1.amazonaws.com",
    "domainPrefix": "abc123xyz",
    "http": {
      "method": "POST",
      "path": "/scans/run",
      "protocol": "HTTP/1.1",
      "sourceIp": "203.0.113.42",
      "userAgent": "Mozilla/5.0 ..."
    },
    "requestId": "HH7m-dash-api-gateway-request-id",
    "routeKey": "POST /scans/run",
    "stage": "$default",
    "time": "27/Nov/2026:04:30:00 +0000",
    "timeEpoch": 1764342000000
  },
  "body": "{\"engine\":\"sast\",\"code\":\"const apiKey = 'sk_live_abc...';\",\"filename\":\"example.js\"}",
  "isBase64Encoded": false
}
```

**Key fields to pull in the handler:**

- `event.requestContext.authorizer.jwt.claims` — who is this user? Use `cognito:groups` for permission check.
- `event.requestContext.requestId` — API Gateway's request ID; nice for logging to correlate with CloudWatch access logs.
- `event.body` — a JSON **string**, parse it with `JSON.parse(event.body)`.
- `event.requestContext.http.method` — will always be `"POST"` for this route, but useful if the handler is shared.

---

## 4. What the orchestrator should DO

1. Parse `event.body`. If missing or malformed → `return response(400, { error: "invalid body" })`.
2. Validate per the rules in §2.
3. Check `cognito:groups` claim includes `"operator"` or `"admin"`. If not → `return response(403, { error: "forbidden" })`.
4. Depending on `engine`, call the scanner's ALB:
   - SAST: `POST http://<alb-dns>:8080/scan/code` with `{ code, filename }`
   - Pentest: `POST http://<alb-dns>:80/scan` with `{ targetUrl }`
5. The audit middleware already running inside the scanner will write two audit records (request + response) to the `AUDIT_BUCKET` S3 bucket, paired by its own `requestId`.
6. Return a response the dashboard can render immediately (§5).

**The ALB DNS name** is an output of Claire's Terraform (`aws_lb.main.dns_name`). The orchestrator can either:

- Read it from an env var the Terraform injects at deploy time (`SCANNER_ALB_DNS`), **or**
- Look it up via `elbv2:DescribeLoadBalancers` at cold-start time.

Env var is simpler; recommend that.

---

## 5. Orchestrator response → dashboard

**Success (synchronous — orchestrator waited for the scanner):**
```json
{
  "scanId": "<the scanner's audit-middleware requestId>",
  "status": "completed",
  "engine": "sast",
  "startedAt": "2026-11-27T04:30:01.234Z",
  "message": "Scan completed; audit records written."
}
```

**Success (async — orchestrator fired-and-forgot):**
```json
{
  "scanId": "<generated uuid>",
  "status": "started",
  "engine": "sast",
  "startedAt": "2026-11-27T04:30:01.234Z",
  "message": "Scan started; poll GET /scans for results."
}
```

Either is fine. **Synchronous is simpler for the demo** — the dashboard will instantly refresh and show the new scan. Async is more scalable but adds polling to the frontend.

**Errors:**
```json
{
  "error": "invalid body" | "forbidden" | "scanner unreachable" | "internal",
  "message": "..."
}
```

Return proper HTTP status codes (400 / 403 / 502 / 500) so the dashboard can show meaningful UI.

---

## 6. Sample orchestrator skeleton (reference, not spec)

Just enough code to show the event-handling shape. Claire owns the final implementation.

```javascript
// orchestrator Lambda handler
const ALB = process.env.SCANNER_ALB_DNS;   // "main-xxx.us-east-1.elb.amazonaws.com"

export const handler = async (event) => {
  const claims = event.requestContext?.authorizer?.jwt?.claims ?? {};
  const groups = (claims["cognito:groups"] ?? "").split(",");

  if (!groups.includes("operator") && !groups.includes("admin")) {
    return response(403, { error: "forbidden" });
  }

  let body;
  try { body = JSON.parse(event.body ?? "{}"); }
  catch { return response(400, { error: "invalid body" }); }

  const { engine } = body;
  if (!["sast", "pentest"].includes(engine)) {
    return response(400, { error: "engine must be sast or pentest" });
  }

  const startedAt = new Date().toISOString();
  try {
    const result = await callScanner(engine, body);
    return response(200, {
      scanId: result.requestId ?? result.scanId ?? "unknown",
      status: "completed",
      engine,
      startedAt,
      message: "Scan completed; audit records written.",
    });
  } catch (err) {
    console.log("scanner call failed", { engine, err: err.message });
    return response(502, { error: "scanner unreachable", message: err.message });
  }
};

async function callScanner(engine, body) {
  const url = engine === "sast"
    ? `http://${ALB}:8080/scan/code`
    : `http://${ALB}:80/scan`;
  const payload = engine === "sast"
    ? { code: body.code, filename: body.filename ?? "untitled.js" }
    : { targetUrl: body.targetUrl };
  const r = await fetch(url, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify(payload),
  });
  if (!r.ok) throw new Error(`scanner ${r.status}`);
  return r.json();
}

function response(status, body) {
  return {
    statusCode: status,
    headers: {
      "Content-Type": "application/json",
      "Access-Control-Allow-Origin": "*",
    },
    body: JSON.stringify(body),
  };
}
```

---

## 7. What Hui still needs to add on her side

1. New route in `apigateway.tf`:
   ```hcl
   locals {
     protected_routes = [
       "GET /scans",
       "GET /scans/{scanId}/findings/{findingId}",
       "POST /scans/{scanId}/export",
       "POST /scans/run",   # NEW
     ]
   }
   ```
2. A second `aws_apigatewayv2_integration` pointed at Claire's orchestrator Lambda (the ARN comes from a Terraform `data` source or an output exported from Claire's workspace).
3. A `aws_lambda_permission` granting API Gateway permission to invoke Claire's Lambda.
4. React button + `POST` request on the frontend (small UI addition — not blocking for demo-as-slides).

---

## 8. Open questions (not blockers)

- **Async vs. sync.** We agreed sync is fine for the demo. If Claire wants async, let Hui know so the dashboard can add polling.
- **Default target for SAST.** When the user clicks "Run SAST scan" without providing code, do we have a built-in vulnerable snippet (e.g., `sast/backend/test-vulnerable.js`) that the orchestrator loads? Or do we require the dashboard to send the code every time? Suggest the dashboard sends it from a built-in library of 3–4 presets.
- **Pentest target for the demo.** The ALB's own SAST endpoint (`http://<alb>:8080/health`) is a valid HTTP target. Shall we use that as the default pentest target so the demo doesn't depend on anything outside Claire's stack?
