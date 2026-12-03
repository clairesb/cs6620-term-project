"""Claire orchestrator Lambda (Python 3.12, HTTP API payload v2).

Handler: main.handler
Env:     SCANNER_ALB_DNS  (injected by Terraform from aws_lb.main.dns_name)
No third-party dependencies (uses urllib).
"""
import base64
import ipaddress
import json
import os
import re
import socket
import urllib.error
import urllib.request
import uuid
from datetime import datetime, timezone
from urllib.parse import urlparse

ALB_DNS = os.environ.get("SCANNER_ALB_DNS")
UPSTREAM_TIMEOUT_S = 25  # HTTP API integration hard limit is 30s
ALLOWED_GROUPS = {"operator", "admin"}

# Limits not in the spec -- adjust as needed
MAX_CODE_BYTES = 256 * 1024
MAX_FILENAME_LEN = 255
DEFAULT_FILENAME = "untitled.js"


def response(status, body):
    return {
        "statusCode": status,
        "headers": {"content-type": "application/json"},
        "body": json.dumps(body),
    }


def error(status, code, message):
    return response(status, {"error": code, "message": message})


def parse_groups(raw):
    """cognito:groups may arrive as 'operator', '[operator admin]' or 'a,b'."""
    if isinstance(raw, list):
        return {str(g) for g in raw}
    if not isinstance(raw, str):
        return set()
    return {g for g in re.split(r"[\s,]+", raw.strip("[]")) if g}


def is_blocked_host(host):
    """The scanner runs on Fargate, where 169.254.170.2 serves task credentials
    and 169.254.169.254 is instance metadata. Never let a user aim it there."""
    if host.lower() in ("localhost", "localhost.localdomain"):
        return True
    try:
        ip = ipaddress.ip_address(host)
    except ValueError:
        return False  # a DNS name; resolution is out of scope here
    return ip.is_loopback or ip.is_link_local or ip.is_unspecified


def validate(payload):
    """Return an error message, or None if valid. May normalise payload."""
    if not isinstance(payload, dict):
        return "body must be a JSON object"

    engine = payload.get("engine")
    if engine == "sast":
        code = payload.get("code")
        filename = payload.get("filename")

        if code is None:
            if filename is not None:
                return "scanning a file by filename is not supported yet; provide 'code'"
            return "'code' is required for engine 'sast'"
        if not isinstance(code, str) or not code:
            return "'code' must be a non-empty string"
        if len(code.encode("utf-8")) > MAX_CODE_BYTES:
            return "'code' is too large"

        if filename is None:
            payload["filename"] = DEFAULT_FILENAME
        elif (
            not isinstance(filename, str)
            or not filename
            or len(filename) > MAX_FILENAME_LEN
            or "/" in filename
            or "\\" in filename
        ):
            return "'filename' is invalid"
        return None

    if engine == "pentest":
        target = payload.get("targetUrl")
        if not isinstance(target, str) or not target:
            return "'targetUrl' is required for engine 'pentest'"
        try:
            u = urlparse(target)
        except ValueError:
            return "'targetUrl' is not a valid URL"
        if u.scheme not in ("http", "https") or not u.hostname:
            return "'targetUrl' must be a valid http(s) URL"
        if is_blocked_host(u.hostname):
            return "'targetUrl' points at a loopback or link-local address"
        return None

    return "'engine' must be 'sast' or 'pentest'"


def call_scanner(url, body, client_request_id=None):
    """POST JSON to the scanner. Returns (status, headers, parsed_body)."""
    headers = {"content-type": "application/json"}
    if client_request_id:
        # The audit middleware stores this as clientRequestId, which lets you
        # correlate API Gateway access logs with the S3 audit records.
        headers["x-request-id"] = str(client_request_id)[:128]
    req = urllib.request.Request(
        url,
        data=json.dumps(body).encode("utf-8"),
        headers=headers,
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=UPSTREAM_TIMEOUT_S) as resp:
        raw = resp.read().decode("utf-8", errors="replace")
        try:
            data = json.loads(raw) if raw else None
        except json.JSONDecodeError:
            data = {"raw": raw}
        return resp.status, resp.headers, data


def extract_scan_id(headers, data):
    """The audit middleware (services/audit/index.js) sets an x-request-id
    response header to the server-generated requestId, which is also the S3
    record key and what dashboard-api uses as the scan id. The body fallback
    and UUID fallback are defensive only."""
    rid = headers.get("x-request-id") if headers else None
    if not rid and isinstance(data, dict):
        rid = data.get("requestId") or data.get("request_id")
    return str(rid) if rid else str(uuid.uuid4())


def handler(event, context):
    ctx = event.get("requestContext") or {}
    request_id = ctx.get("requestId")
    claims = ((ctx.get("authorizer") or {}).get("jwt") or {}).get("claims") or {}

    # Never log the body: SAST submissions may contain real secrets.
    print(json.dumps({
        "msg": "scan request",
        "requestId": request_id,
        "sub": claims.get("sub"),
        "route": event.get("routeKey"),
    }))

    try:
        if not ALB_DNS:
            print(json.dumps({"msg": "SCANNER_ALB_DNS not set", "requestId": request_id}))
            return error(500, "internal", "Server misconfigured.")

        # Authorize first so unauthorized callers learn nothing about validation.
        groups = parse_groups(claims.get("cognito:groups"))
        if not (groups & ALLOWED_GROUPS):
            print(json.dumps({"msg": "forbidden", "requestId": request_id,
                              "sub": claims.get("sub"), "groups": sorted(groups)}))
            return error(403, "forbidden", "You do not have permission to run scans.")

        # Parse body
        try:
            raw = event.get("body")
            if not raw:
                raise ValueError("empty")
            if event.get("isBase64Encoded"):
                raw = base64.b64decode(raw).decode("utf-8")
            payload = json.loads(raw)
        except (ValueError, UnicodeDecodeError):
            return error(400, "invalid body", "Request body is missing or not valid JSON.")

        problem = validate(payload)
        if problem:
            return error(400, "invalid body", problem)

        # Build upstream request (only whitelisted fields are forwarded)
        engine = payload["engine"]
        if engine == "sast":
            url = f"http://{ALB_DNS}:8080/scan/code"
            upstream_body = {"code": payload["code"], "filename": payload["filename"]}
        else:
            url = f"http://{ALB_DNS}:80/scan"
            upstream_body = {"targetUrl": payload["targetUrl"]}

        started_at = (
            datetime.now(timezone.utc).isoformat(timespec="milliseconds").replace("+00:00", "Z")
        )

        try:
            status, headers, data = call_scanner(url, upstream_body, request_id)
        except urllib.error.HTTPError as e:
            print(json.dumps({"msg": "scanner returned error", "requestId": request_id,
                              "engine": engine, "upstreamStatus": e.code}))
            return error(502, "scanner unreachable", f"Scanner returned HTTP {e.code}.")
        except (urllib.error.URLError, socket.timeout, TimeoutError, ConnectionError) as e:
            print(json.dumps({"msg": "scanner call failed", "requestId": request_id,
                              "engine": engine, "error": str(e)}))
            return error(502, "scanner unreachable", "Could not reach the scanner (or it timed out).")

        print(json.dumps({"msg": "scanner responded", "requestId": request_id,
                          "engine": engine, "upstreamStatus": status}))

        return response(200, {
            "scanId": extract_scan_id(headers, data),
            "status": "completed",
            "engine": engine,
            "startedAt": started_at,
            "message": "Scan completed; audit records written.",
        })

    except Exception as e:  # last-resort guard so the dashboard always gets JSON
        print(json.dumps({"msg": "unhandled error", "requestId": request_id,
                          "error": repr(e)}))
        return error(500, "internal", "Unexpected server error.")