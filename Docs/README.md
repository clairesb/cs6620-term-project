# Docs/ — Team-Shared Documentation

Short guide to what's in this folder and who it's for. Personal milestone prep lives here too but is `.gitignore`'d at the repo root and never pushed.

## Team-shared (committed)

| File | What it is | Who it's for |
|---|---|---|
| `PROPOSAL.md` | Original project proposal | Whole team + instructor |
| `REVIEW_NOTES.md` | Proposal-stage review notes | Whole team |
| `SUBMISSION.md` | Earlier submission notes | Whole team |
| `ROLE3_WALKTHROUGH.md` | Bilingual (EN + CN) deep-dive on Hui's slice: Cognito, API Gateway, dashboard-api Lambda, React | Teammates onboarding to the dashboard slice; also useful as a self-review doc for Milestone 1 |
| `architecture.html` | Milestone 1 architecture — Hui's slice with teammate work grayed out | History / Milestone 1 submission artifact |
| `architecture-integrated.html` | **Milestone 2 integrated architecture.** What changed from the proposal + end-to-end diagram + compliance-loop sequence + integration contract + ownership map + lessons learned | Deck source for Milestone 2 presentation |
| `ORCHESTRATOR_API_CONTRACT.md` | Event-payload spec for Claire's write-side orchestrator Lambda: route, request body, API Gateway v2 event example, response shape, reference skeleton | Claire (building the orchestrator); Hui (wiring the API Gateway route) |

## Personal milestone prep (`.gitignore`'d; stays on local laptop)

| File | What it is |
|---|---|
| `SESSION_STATE.md` | Cold-start briefing in case the Claude Code tab closes mid-sprint |
| `DEMO_SCRIPT.md` | Word-for-word Milestone 1 video script |
| `MILESTONE1_RUNBOOK.md` | Milestone 1 deploy commands |
| `TODAY_ACTION_PLAN.md` | Milestone 1 deadline-day action plan |
| `MILESTONE2_SLIDES_OUTLINE.md` | Slide-by-slide outline for the Milestone 2 presentation |
| `MILESTONE2_INTEGRATION_CHECKLIST.md` | Operational runbook for integration day |
| `REFLECTION_HuiLuo.*` | Individual reflection submission |

## Course materials (`.gitignore`'d)

Course assignment PDFs (`Project Milestone 2.pdf`, `Individual Project Implementation Milestone 1.pdf`, etc.) live here for reference but are gitignored since they're course IP.

## How to view the HTML diagrams

```bash
open Docs/architecture-integrated.html
open Docs/architecture.html
```

Both are self-contained — Mermaid is loaded from a CDN, no build step required.
