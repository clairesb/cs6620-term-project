# frontend/ — React Compliance Dashboard

The React SPA a compliance officer uses to view scans, inspect findings, and export evidence bundles. Part of **Hui's slice** (Frontend + Integration).

## Stack

- **Vite** + **React 18** + **TypeScript**
- **AWS Amplify Auth v6** for the Cognito OAuth code flow
- Talks to API Gateway (deployed by `infra/dashboard/`) via Bearer JWT

## Dev loop

```bash
npm install
cp .env.example .env.local        # then fill from `terraform output frontend_env_block` in infra/dashboard/
npm run dev                       # http://localhost:5173
```

## What each file does

- `src/main.tsx` — app entry; wires up React Router.
- `src/App.tsx` — top-level layout; sign-in / sign-out button; renders routes only when session exists.
- `src/lib/amplify.ts` — Amplify Auth config; reads `VITE_*` env vars.
- `src/lib/api.ts` — authenticated `fetch` wrappers; grabs current JWT via `fetchAuthSession()` and attaches it as `Authorization: Bearer ...`.
- `src/pages/Scans.tsx` — scan list (both SAST + Pentest) with per-row export button.
- `src/pages/FindingDetail.tsx` — single finding deep-dive.

## Integration

- Cognito User Pool + API Gateway are built by `infra/dashboard/`.
- Scan data comes from the `dashboard-api` Lambda, which reads Claire's audit S3 bucket.
- "Run scan now" (future) will hit `POST /scans/run`, served by Claire's orchestrator Lambda. Contract: `../Docs/milestone-2/ORCHESTRATOR_API_CONTRACT.md`.

## Architecture docs

- `../Docs/milestone-1/ROLE3_WALKTHROUGH.md` — bilingual deep-dive (EN + CN) on how the pieces fit
- `../Docs/milestone-2/architecture-integrated.html` — Milestone 2 integrated diagram (`open` in a browser)
