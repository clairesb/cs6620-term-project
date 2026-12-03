
-- 1. Main table storing all response events (pentest, sast, and error responses)
CREATE TABLE IF NOT EXISTS audit_events (
    request_id            UUID PRIMARY KEY,
    service               VARCHAR(50) NOT NULL,          -- 'pentest' or 'sast'
    timestamp             TIMESTAMPTZ NOT NULL,
    received_at           TIMESTAMPTZ NOT NULL,
    duration_ms           INTEGER NOT NULL,
    
    -- Caller metadata
    caller_ip             VARCHAR(64),
    caller_user_agent     TEXT,
    
    -- Request metadata (omitting content-length & bodySha256)
    request_method        VARCHAR(16) NOT NULL,
    request_path          TEXT NOT NULL,
    request_headers       JSONB,
    request_body          JSONB,
    target                TEXT,                          -- targetUrl (pentest) or filename (sast)
    
    -- Response metadata (omitting content-length, etag, bytes & bodySha256)
    response_status       INTEGER NOT NULL,              -- 200 for success, 400/500 for errors
    response_headers      JSONB,
    success               BOOLEAN DEFAULT FALSE,         -- false when response_status >= 400
    error_code            TEXT,                          -- populated on failed/aborted responses
    error_message         TEXT,                          -- populated on failed/aborted responses
    scanned_at            TIMESTAMPTZ,
    
    -- Flexible summary & full payload (covers pentest summary, sast summary, and error bodies)
    summary               JSONB,
    response_body         JSONB NOT NULL
);

-- 2. Unified findings table (stores pentest results[] and sast vulnerabilities[]; empty on errors)
CREATE TABLE IF NOT EXISTS scan_findings (
    id                    SERIAL PRIMARY KEY,
    request_id            UUID NOT NULL REFERENCES audit_events(request_id) ON DELETE CASCADE,
    finding_code          VARCHAR(100) NOT NULL,         -- 'id' (e.g., 'SQL_INJECTION', 'HARDCODED_SECRET')
    name                  TEXT NOT NULL,
    status                VARCHAR(32),                   -- 'PASS', 'FAIL', 'WARNING', 'ERROR' (pentest)
    severity              VARCHAR(32),                   -- 'HIGH', 'MEDIUM', 'LOW'
    details               TEXT,                          -- 'details' (pentest) or 'description'/'message' (sast)
    file_path             TEXT,                          -- 'file' (sast)
    line_number           INTEGER,                       -- 'line' (sast)
    column_number         INTEGER,                       -- 'column' (sast)
    evidence              TEXT,                          -- 'evidence' (sast)
    raw_finding           JSONB NOT NULL                 -- full item object for zero data loss
);

-- Indexes for fast dashboard queries
CREATE INDEX IF NOT EXISTS idx_audit_events_service ON audit_events(service);
CREATE INDEX IF NOT EXISTS idx_audit_events_status ON audit_events(response_status);
CREATE INDEX IF NOT EXISTS idx_audit_events_timestamp ON audit_events(timestamp DESC);
CREATE INDEX IF NOT EXISTS idx_scan_findings_severity ON scan_findings(severity);
CREATE INDEX IF NOT EXISTS idx_scan_findings_status ON scan_findings(status);
