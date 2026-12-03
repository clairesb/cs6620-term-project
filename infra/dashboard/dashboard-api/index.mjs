// Dashboard-API Lambda — the READ side of the compliance loop.
// Reads Claire's audit-log S3 bucket and reshapes request/response records
// into the scan + finding shape the React dashboard expects.
//
// Pairs with Claire's planned WRITE-side "orchestrator" Lambda, which
// triggers scans (EventBridge cron or dashboard button -> ALB -> ECS). We
// are the reader; her orchestrator is the writer.
//
// Audit records are written by sast/backend/audit_trail.js and
// pentest/backend/audit_trail.js running in ECS Fargate (see Claire's main.tf
// on branch claire-dev). Each HTTP request to a scanner produces two records:
// phase="request" and phase="response". We pair them by requestId.
//
// Env vars:
//   AUDIT_BUCKET (optional)  — bucket name. Defaults to audit-logs-<accountId>-<region>.
//   AWS_REGION               — provided by Lambda runtime.
//   LOG_LEVEL (optional)     — "debug" to see per-record parsing output.

import {
  S3Client,
  ListObjectsV2Command,
  GetObjectCommand,
} from "@aws-sdk/client-s3";
import { getSignedUrl } from "@aws-sdk/s3-request-presigner";
import { STSClient, GetCallerIdentityCommand } from "@aws-sdk/client-sts";

const REGION = process.env.AWS_REGION ?? "us-east-1";
const LOG_LEVEL = process.env.LOG_LEVEL ?? "info";

const s3 = new S3Client({ region: REGION });
const sts = new STSClient({ region: REGION });

let cachedBucket = process.env.AUDIT_BUCKET;

async function resolveBucket() {
  if (cachedBucket) return cachedBucket;
  const { Account } = await sts.send(new GetCallerIdentityCommand({}));
  cachedBucket = `audit-logs-${Account}-${REGION}`;
  return cachedBucket;
}

const debug = (...a) => {
  if (LOG_LEVEL === "debug") console.log(...a);
};

// ------------------------------------------------------------- HTTP helpers
function response(status, body) {
  return {
    statusCode: status,
    headers: {
      "Content-Type": "application/json",
      "Access-Control-Allow-Origin": "*",
      "Access-Control-Allow-Headers": "Authorization, Content-Type",
      "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
    },
    body: JSON.stringify(body),
  };
}

// ------------------------------------------------------------- S3 fetch + parse
async function listRecentObjects(bucket, limit = 200) {
  const out = await s3.send(
    new ListObjectsV2Command({ Bucket: bucket, MaxKeys: limit }),
  );
  const contents = out.Contents ?? [];
  // Newest first
  return contents
    .filter((o) => o.Key && o.Size > 0)
    .sort((a, b) => (b.LastModified?.getTime() ?? 0) - (a.LastModified?.getTime() ?? 0));
}

async function fetchRecord(bucket, key) {
  try {
    const obj = await s3.send(new GetObjectCommand({ Bucket: bucket, Key: key }));
    const text = await obj.Body.transformToString();
    return { key, record: JSON.parse(text) };
  } catch (err) {
    debug("failed to fetch/parse", key, err.message);
    return null;
  }
}

// ------------------------------------------------------------- Shape adapters
// Turn Claire's audit record pair into a dashboard "scan".
// If only one phase is present, we still return a usable scan with
// partial data (startedAt from request-phase, findings empty).
function buildScan(requestRec, responseRec, s3Key) {
  const rec = responseRec ?? requestRec;
  if (!rec) return null;
  const engine = rec.service; // "sast" | "pentest"
  const scanId = rec.requestId ?? rec.clientRequestId ?? s3Key;
  const startedAt = rec.receivedAt ?? rec.timestamp ?? new Date().toISOString();

  const target = guessTarget(rec, engine);
  const responseBody = responseRec?.response?.body;
  const status =
    responseRec?.response?.status && responseRec.response.status < 400
      ? "completed"
      : responseRec
        ? "failed"
        : "running";

  const findings = responseBody ? extractFindings(responseBody, engine, scanId) : [];
  const counts = countBySeverity(findings);

  return {
    id: scanId,
    engine,
    target,
    startedAt,
    status,
    counts,
    findings: findings.map(({ id, severity, title }) => ({ id, severity, title })),
    _s3Key: s3Key, // used by export + finding-detail lookup
  };
}

function guessTarget(rec, engine) {
  const body = rec.request?.body;
  if (engine === "pentest" && body?.targetUrl) return body.targetUrl;
  if (engine === "sast" && body?.filename) return body.filename;
  if (engine === "sast" && rec.request?.path === "/scan/file" && body?.filePath)
    return body.filePath;
  return rec.request?.path ?? "unknown";
}

// Pull a flat findings array out of whichever scanner response body we got.
function extractFindings(body, engine, scanId) {
  if (!body || typeof body !== "object") return [];

  // SAST: body.vulnerabilities[]
  if (engine === "sast" && Array.isArray(body.vulnerabilities)) {
    return body.vulnerabilities.map((v, i) => ({
      id: `v${i}`,
      scanId,
      severity: (v.severity ?? "LOW").toUpperCase(),
      title: v.type ?? v.message ?? "Vulnerability detected",
      description: v.description ?? v.message ?? "",
      file: v.file ?? body.filename,
      line: v.line,
      recommendation: v.recommendation ?? v.message,
    }));
  }

  // Pentest: body.results[] — each result may or may not have findings[]
  if (engine === "pentest" && Array.isArray(body.results)) {
    const flat = [];
    body.results.forEach((r, i) => {
      // One result => one "finding" summary; if r.findings has sub-items, include them too.
      const base = {
        id: `r${i}`,
        scanId,
        severity: (r.severity ?? (r.status === "FAIL" ? "HIGH" : "LOW")).toUpperCase(),
        title: r.testName ?? r.testId ?? `Test ${i + 1}`,
        description: r.details ?? r.description ?? "",
      };
      flat.push(base);
      if (Array.isArray(r.findings)) {
        r.findings.forEach((f, j) =>
          flat.push({
            id: `r${i}f${j}`,
            scanId,
            severity: base.severity,
            title: f.issue ?? f.title ?? `Finding ${j + 1}`,
            description: f.evidence ?? f.description ?? "",
          }),
        );
      }
    });
    return flat;
  }

  return [];
}

function countBySeverity(findings) {
  const counts = { high: 0, medium: 0, low: 0 };
  for (const f of findings) {
    const s = (f.severity ?? "").toLowerCase();
    if (s in counts) counts[s]++;
  }
  return counts;
}

// ------------------------------------------------------------- Scan assembly
async function listScans() {
  const bucket = await resolveBucket();
  let objects = [];
  try {
    objects = await listRecentObjects(bucket, 500);
  } catch (err) {
    console.log("audit bucket read failed", { bucket, err: err.message });
    return { scans: [], warning: `Audit bucket "${bucket}" unreachable: ${err.message}` };
  }

  if (objects.length === 0) {
    return { scans: [], warning: `Audit bucket "${bucket}" is empty.` };
  }

  // Fetch the newest ~50 records in parallel. Each HTTP call to a scanner produces
  // two records (request + response), so 50 records ≈ 25 scans.
  const recent = objects.slice(0, 50);
  const fetched = (await Promise.all(recent.map((o) => fetchRecord(bucket, o.Key)))).filter(Boolean);

  // Group by requestId. Track the S3 key of the response-phase record so we can
  // generate a presigned URL to the richest audit evidence later.
  const byId = new Map();
  for (const { key, record } of fetched) {
    const id = record.requestId ?? record.clientRequestId ?? key;
    const entry = byId.get(id) ?? { requestRec: null, responseRec: null, key };
    if (record.phase === "request") entry.requestRec = record;
    else if (record.phase === "response") {
      entry.responseRec = record;
      entry.key = key; // prefer response-phase key for evidence export
    } else {
      entry.requestRec ??= record; // unknown phase — treat as request-ish
    }
    byId.set(id, entry);
  }

  const scans = [...byId.values()]
    .map(({ requestRec, responseRec, key }) => buildScan(requestRec, responseRec, key))
    .filter(Boolean)
    .sort((a, b) => (b.startedAt > a.startedAt ? 1 : -1));

  return { scans };
}

async function getFinding(scanId, findingId) {
  const bucket = await resolveBucket();
  // We don't have a direct index, so we read the recent window and search.
  // Cheap enough for a demo. For production, a DynamoDB index would be right.
  const data = await listScans();
  const scan = data.scans.find((s) => s.id === scanId);
  if (!scan) return { error: "scan not found" };

  const record = (await fetchRecord(bucket, scan._s3Key))?.record;
  const body = record?.response?.body;
  const full = extractFindings(body, scan.engine, scanId);
  const match = full.find((f) => f.id === findingId);
  if (!match) return { error: "finding not found", scanId, findingId };
  return match;
}

async function exportEvidence(scanId) {
  const bucket = await resolveBucket();
  const data = await listScans();
  const scan = data.scans.find((s) => s.id === scanId);
  if (!scan) return { error: "scan not found", scanId };

  // Presign a GET URL to the raw audit record. Auditors can download the
  // exact JSON that was written at scan time.
  const url = await getSignedUrl(
    s3,
    new GetObjectCommand({ Bucket: bucket, Key: scan._s3Key }),
    { expiresIn: 60 * 15 },
  );
  return {
    scanId,
    bundleUrl: url,
    s3Key: scan._s3Key,
    expiresIn: "15 minutes",
    generatedAt: new Date().toISOString(),
  };
}

// ------------------------------------------------------------- Handler
export const handler = async (event) => {
  const method = event.requestContext?.http?.method ?? event.httpMethod;
  const path = event.rawPath ?? event.path ?? "";

  console.log(JSON.stringify({
    method,
    path,
    claims: event.requestContext?.authorizer?.jwt?.claims,
  }));

  if (method === "OPTIONS") return response(204, {});
  if (method === "GET" && path === "/health") return response(200, { ok: true });

  try {
    if (method === "GET" && path === "/scans") {
      return response(200, await listScans());
    }

    const findingMatch = path.match(/^\/scans\/([^/]+)\/findings\/([^/]+)$/);
    if (method === "GET" && findingMatch) {
      const [, scanId, findingId] = findingMatch;
      const result = await getFinding(scanId, findingId);
      return response(result.error ? 404 : 200, result);
    }

    const exportMatch = path.match(/^\/scans\/([^/]+)\/export$/);
    if (method === "POST" && exportMatch) {
      const [, scanId] = exportMatch;
      const result = await exportEvidence(scanId);
      return response(result.error ? 404 : 200, result);
    }

    return response(404, { error: "no route", method, path });
  } catch (err) {
    console.log("handler error", { err: err.message, stack: err.stack });
    return response(500, { error: "internal", message: err.message });
  }
};
