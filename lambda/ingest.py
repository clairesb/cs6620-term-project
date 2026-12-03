"""
S3 -> Postgres ingester for audit response files.

Triggered by s3:ObjectCreated:* on keys ending in "-response.json".
Writes one row to audit_events and N rows to scan_findings per file.
Safe to run twice on the same file (S3 can deliver an event more than once).
"""
import json
import os
import ssl
import urllib.parse

import boto3

s3 = boto3.client("s3")

REDACT_HEADERS = {"authorization", "cookie", "x-api-key", "proxy-authorization"}

INSERT_EVENT = """
INSERT INTO audit_events (
    request_id, service, timestamp, received_at, duration_ms,
    caller_ip, caller_user_agent,
    request_method, request_path, request_headers, request_body, target,
    response_status, response_headers, success, error_code, error_message,
    scanned_at, summary, response_body
) VALUES (
    %s::uuid, %s, %s::timestamptz, %s::timestamptz, %s,
    %s, %s,
    %s, %s, %s::jsonb, %s::jsonb, %s,
    %s, %s::jsonb, %s, %s, %s,
    %s::timestamptz, %s::jsonb, %s::jsonb
)
ON CONFLICT (request_id) DO NOTHING
RETURNING request_id
"""

INSERT_FINDING = """
INSERT INTO scan_findings (
    request_id, finding_code, name, status, severity, details,
    file_path, line_number, column_number, evidence, raw_finding
) VALUES (%s::uuid, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s::jsonb)
"""


def _j(value):
    """JSON-encode for a jsonb column; None -> SQL NULL."""
    return None if value is None else json.dumps(value)


def _redact(headers):
    if not isinstance(headers, dict):
        return headers
    return {k: ("[REDACTED]" if k.lower() in REDACT_HEADERS else v) for k, v in headers.items()}


def _extract_error(status, body):
    """Return (success, error_code, error_message). Adjust to your real error shape."""
    body_dict = body if isinstance(body, dict) else {}
    failed = status >= 400 or body_dict.get("success") is False
    if not failed:
        return True, None, None

    err = body_dict.get("error")
    if isinstance(err, dict):
        code = err.get("code") or err.get("name")
        message = err.get("message")
    else:
        code = body_dict.get("code") or body_dict.get("errorCode") or (err if isinstance(err, str) else None)
        message = body_dict.get("message") or body_dict.get("details")
    return False, code, message


def build_event_params(doc):
    req = doc.get("request") or {}
    resp = doc.get("response") or {}
    caller = doc.get("caller") or {}
    body = resp.get("body")
    body_dict = body if isinstance(body, dict) else {}
    req_body = req.get("body") if isinstance(req.get("body"), dict) else {}

    status = int(resp["status"])
    success, error_code, error_message = _extract_error(status, body)

    # pentest -> targetUrl, sast -> filename
    target = body_dict.get("targetUrl") or req_body.get("targetUrl") or body_dict.get("filename")

    return (
        doc["requestId"],
        doc["service"],
        doc["timestamp"],
        doc["receivedAt"],
        int(doc["durationMs"]),
        caller.get("ip"),
        caller.get("userAgent"),
        req.get("method", "UNKNOWN"),
        req.get("path", ""),
        _j(_redact(req.get("headers"))),
        _j(req.get("body")),
        target,
        status,
        _j(_redact(resp.get("headers"))),
        success,
        error_code,
        error_message,
        body_dict.get("scannedAt"),
        _j(body_dict.get("summary")),
        _j(body if body is not None else {}),
    )


def build_finding_params(request_id, item):
    if not isinstance(item, dict):
        item = {"value": item}
    line = item.get("line")
    column = item.get("column")
    return (
        request_id,
        item.get("id") or "UNKNOWN",
        item.get("name") or item.get("id") or "unknown",
        item.get("status"),
        item.get("severity"),
        item.get("details") or item.get("description") or item.get("message"),
        item.get("file"),
        line if isinstance(line, int) else None,
        column if isinstance(column, int) else None,
        item.get("evidence"),
        json.dumps(item),
    )


def ingest(conn, doc):
    """Insert one response document. Returns number of findings written (0 if duplicate)."""
    cur = conn.cursor()
    cur.execute(INSERT_EVENT, build_event_params(doc))
    if cur.fetchone() is None:  # already ingested
        conn.rollback()
        return 0

    body = (doc.get("response") or {}).get("body")
    body = body if isinstance(body, dict) else {}
    items = body.get("results") or body.get("vulnerabilities") or []  # pentest | sast
    for item in items:
        cur.execute(INSERT_FINDING, build_finding_params(doc["requestId"], item))
    conn.commit()
    return len(items)


def _connect():
    import pg8000.dbapi

    # RDS Postgres 16 forces SSL. We encrypt but skip CA verification
    # (no RDS CA bundle shipped in the zip).
    ctx = ssl.create_default_context()
    ctx.check_hostname = False
    ctx.verify_mode = ssl.CERT_NONE
    return pg8000.dbapi.connect(
        host=os.environ["DB_HOST"],
        port=int(os.environ.get("DB_PORT", "5432")),
        database=os.environ["DB_NAME"],
        user=os.environ["DB_USER"],
        password=os.environ["DB_PASSWORD"],
        ssl_context=ctx,
        timeout=10,
    )


def handler(event, context):
    conn = None
    try:
        for rec in event.get("Records", []):
            bucket = rec["s3"]["bucket"]["name"]
            key = urllib.parse.unquote_plus(rec["s3"]["object"]["key"])

            if not key.endswith("-response.json"):
                print(f"skip (not a response file): {key}")
                continue

            doc = json.loads(s3.get_object(Bucket=bucket, Key=key)["Body"].read())
            if doc.get("phase") != "response":
                print(f"skip (phase={doc.get('phase')}): {key}")
                continue

            conn = conn or _connect()
            try:
                n = ingest(conn, doc)
            except Exception:
                conn.rollback()
                raise
            print(f"ingested {key}: request_id={doc['requestId']} findings={n}")
    finally:
        if conn is not None:
            conn.close()

# Thanks Claude