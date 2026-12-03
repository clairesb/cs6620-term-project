# Docs/ — Team-Shared Documentation

Organized by **project stage**. Open any subfolder's files to review what was produced at that stage. Personal milestone prep lives in these same folders but is `.gitignore`'d at the repo root, so only files meant for teammates make it onto the remote.

## Layout

```
Docs/
├── README.md                         (this file — index)
├── proposal/                         ← proposal stage
├── milestone-1/                      ← first individual-video milestone (Nov 19, 2026)
├── milestone-2/                      ← group-integration milestone (Dec 3, 2026)
└── reference/                        ← cross-stage working notes
```

---

## `proposal/` — Proposal Stage (team-shared)

| File | What it is |
|---|---|
| `PROPOSAL.md` | Original project proposal |
| `REVIEW_NOTES.md` | Proposal-stage review notes |
| `SUBMISSION.md` | Earlier submission notes |
| `SUBMISSION.pdf` | Earlier submission PDF |

## `milestone-1/` — Individual Implementation Video (team + personal)

**Team-shared (committed):**
| File | What it is |
|---|---|
| `ROLE3_WALKTHROUGH.md` | Bilingual (EN + CN) deep-dive on Hui's slice: Cognito, API Gateway, dashboard-api Lambda, React |
| `architecture.html` | Milestone 1 architecture diagram — Hui's slice with teammate work grayed out |

**Personal prep (`.gitignore`'d; local only):**
| File | What it is |
|---|---|
| `DEMO_SCRIPT.md` | Word-for-word 4–6 min video script |
| `MILESTONE1_RUNBOOK.md` | Deploy commands for the Milestone 1 session |
| `TODAY_ACTION_PLAN.md` | Deadline-day action plan |
| `REFLECTION_HuiLuo.{md,pdf}` | Individual reflection submission |

## `milestone-2/` — Group Integration Video (team + personal)

**Team-shared (committed):**
| File | What it is |
|---|---|
| `architecture-integrated.html` | **Milestone 2 integrated architecture.** What changed from the proposal + end-to-end diagram + compliance-loop sequence + integration contract + ownership map + lessons learned |
| `ORCHESTRATOR_API_CONTRACT.md` | Event-payload spec for Claire's write-side orchestrator Lambda: route, request body, API Gateway v2 event example, response shape, reference skeleton |

**Personal prep (`.gitignore`'d):**
| File | What it is |
|---|---|
| `MILESTONE2_SLIDES_OUTLINE.md` | Slide-by-slide outline for the Milestone 2 presentation |
| `MILESTONE2_INTEGRATION_CHECKLIST.md` | Operational runbook for integration day |

**Course material (`.gitignore`'d):**
- `Project Milestone 2.pdf` — assignment PDF

## `reference/` — Cross-Stage Working Notes (`.gitignore`'d)

| File | What it is |
|---|---|
| `SESSION_STATE.md` | Cold-start briefing for picking up ongoing work after a tab close |

---

## How to view the HTML diagrams

```bash
open Docs/milestone-1/architecture.html
open Docs/milestone-2/architecture-integrated.html
```

Both are self-contained — Mermaid is loaded from a CDN, no build step required.
