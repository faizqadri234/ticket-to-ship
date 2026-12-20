# ticket-to-ship: ADLC design (v1 draft)

Status: draft for review · 20 December 2026

This document describes how ticket-to-ship grows from "one Claude fixes a ticket" into a small
agent development life cycle (ADLC): **BA → Dev → QA → Review → Build → Release**, plus a
scheduled **PM** report. Read this first, then the build plan at the end.

---

## 1. Goals and non-goals

**Goals**
- Better tickets before code: a BA agent turns a rough ticket into acceptance criteria, and asks
  when something is unclear.
- Independent checking: a QA agent that didn't write the code tests it against those criteria.
- Spend Claude usage wisely: a cheap model where it's enough, a strong model only where needed.
- A human stays in control: approval gates and merging stay human; nothing merges or deploys by
  itself.
- Stay within the Claude directory policy: Markdown-only plugin, exact tool lists, user approval,
  documented in the README.

**Non-goals (v1)**
- Automatic merge or deploy to production. That's the later "ideas to production" product.
- iOS device builds, and multiple repositories per ticket.
- Running agents in parallel. Stages run one after another; isolation matters more than speed.

---

## 2. The big picture

```
                         Jira (state machine = statuses)
   ┌─────────────┐   ┌───────────┐   ┌──────────────┐   ┌─────────────┐   ┌───────────┐
   │ To Do       │──▶│ Refining  │──▶│ Ready for Dev│──▶│ In Progress │──▶│ In Review │──▶ Done
   │ +claude-fix │   │ (BA)      │   │ (gate)       │   │ (Dev→QA)    │   │ (PR+build)│  (human)
   └─────────────┘   └────┬──────┘   └──────────────┘   └─────────────┘   └───────────┘
                          │ question?
                          ▼
                     ┌──────────┐  person replies in a comment
                     │Needs Info│──────────────────────────▶ back to Refining
                     └──────────┘

   Each arrow that needs an agent = a Jira Automation rule → GitHub repository_dispatch
   with {"key": "APP-12", "stage": "refine" | "build"} → .github/workflows/ticket.yml
```

**Stages** keep every GitHub run short. Nothing waits for hours inside Actions. Jira starts the
next stage when the ticket moves.

| Stage | Started by | Jobs that run |
|---|---|---|
| `refine` | Ticket created with the label, or a reply on a `needs-info` ticket | BA |
| `build` | Ticket moved to **Ready for Dev** (your approval), or automatically after BA for size S when `auto_approve` allows it | Dev → QA → (one rework: Dev → QA) → Review → Build |
| `rework` *(v1.1)* | A PR comment `/rework <notes>` by a repo collaborator | Dev → QA → Review → Build |

---

## 3. Jira setup

**Statuses** (the setup skill helps add the missing ones; any that don't exist are simply
skipped, as today):
`To Do` → `Refining` → `Needs Info` → `Ready for Dev` → `In Progress` → `In Review` → `Done`

**Labels**
| Label | Set by | Meaning |
|---|---|---|
| `claude-fix` | person | Opt in: agents may work on this ticket |
| `needs-info` | BA job | Waiting for a person's answer |
| `size-s` / `size-m` / `size-l` | BA job | The BA's size estimate (visible on the board) |
| `risk-high` | BA job | Touches auth, payments, data migrations, many modules… |
| `model-opus` / `model-sonnet` | person (optional) | Override the model choice for Dev |

**Automation rules** (all send the same web request as today, with a different `stage`):
| Rule | Trigger | Condition | Body `client_payload` |
|---|---|---|---|
| R1 "Refine with Claude" | Work item created | label `claude-fix` | `{"key":"{{issue.key}}","stage":"refine"}` |
| R2 "Answer to Claude" | Work item commented | label `needs-info` | `{"key":"{{issue.key}}","stage":"refine","reason":"reply"}` |
| R3 "Build with Claude" | Work item transitioned to **Ready for Dev** | label `claude-fix` | `{"key":"{{issue.key}}","stage":"build"}` |

Loop guards (inside the workflow, so a misconfigured rule can't loop):
- Every comment the pipeline writes starts with `[ticket-to-ship]`. R2 runs skip when the newest
  comment is the pipeline's own.
- The workflow never moves a ticket *to* `Ready for Dev`. For auto-approved size S it continues
  straight into `build` in the same run and moves the ticket to `In Progress`, so R3 can't fire
  twice.
- A per-ticket lock (`concurrency: ticket-<KEY>`) queues runs for the same ticket.

---

## 4. The agents

Every agent is one `claude -p` run in its own job (a fresh runner), with:
- its own prompt file in `.github/claude/`;
- an **exact tool list**: no permission-mode flag, no wildcards, no web tools;
- only the secret it needs (`CLAUDE_CODE_OAUTH_TOKEN`), with Jira, Slack and GitHub tokens
  blanked;
- its model from the config (§6).

Every agent's output ends with a **fixed hand-off block** (§5). The workflow, not the agent,
posts results to Jira, GitHub and Slack.

### 4.1 BA agent (refine stage)
| | |
|---|---|
| Input | `.ticket/ticket.md`: title, description, all comments (people's answers included) |
| Tools | `Read, Glob, Grep`: reads the code to ground the spec, changes nothing |
| Model | `ba` (default `haiku`; `sonnet` for complex domains) |
| Output | The **spec** (§5.1), or **one question** |
| Workflow then | **Question:** Jira comment, label `needs-info`, status `Needs Info`, Slack DM. **Spec:** Jira comment `[ticket-to-ship:spec]` and size/risk labels, then either the size is auto-approved (§6) and the run continues into `build`, or the status stays `Refining` and a Slack DM says "spec ready: review it and move the ticket to Ready for Dev to build". |
| Limits | At most 2 question rounds. On the 3rd the BA must write the spec with its assumptions listed. |

People can **edit the spec comment** in Jira before approving. The build stage always reads the
latest `[ticket-to-ship:spec]` comment, so the edited version wins.

### 4.2 Dev agent (build stage)
| | |
|---|---|
| Input | The ticket, the latest spec, and, on rework, the QA report (§5.3) |
| Tools | `Read, Edit, Write, Glob, Grep, Bash(<check command>)`, the check by its exact path |
| Model | From the routing table by size/risk (§6), or the `model-*` label override |
| Output | Code changes plus the **dev summary** (§5.2). It becomes the PR description. |
| Workflow then | Protected-path guard → check command → branch `claude/<KEY>` → PR → status `In Progress` |
| Escalation | If the check fails after Dev finishes, run Dev **once more** with `escalate_model` and the check output |

### 4.3 QA agent (build stage, after Dev)
| | |
|---|---|
| Input | The spec (acceptance criteria), the diff, and the repo. It does **not** see Dev's reasoning. |
| Tools | `Read, Edit, Write, Glob, Grep, Bash(<test command>)` |
| Guard | After QA runs, any changed file **outside the test paths** (`test_paths` in the config) fails the job. QA can add or modify tests only. |
| Model | `qa` (default `sonnet`) |
| Output | New or updated tests plus the **QA report** (§5.3): each criterion → test → pass/fail |
| Workflow then | Tests are committed to the PR branch, and the report is posted as a PR comment. **FAIL** and no rework done yet → Dev rework (with the report) → QA again. Still FAIL → status stays `In Progress`, Slack "needs a human". |
| Size S | `qa.depth: light` for S: runs the existing tests and checks each criterion by reading, without writing new tests |

### 4.4 Review agent (build stage, after QA passes)
| | |
|---|---|
| Input | The diff, the spec, and the QA report |
| Tools | `Read, Glob, Grep` |
| Model | `review` (default `sonnet`) |
| Output | The **review** (§5.4): LOOKS GOOD / NEEDS CHANGES, with `path:line` findings |
| Workflow then | PR comment plus a Slack DM. NEEDS CHANGES doesn't loop automatically; a human decides (or uses `/rework` in v1.1). |

### 4.5 Build (existing, unchanged)
`build.yml` on the PR branch: check → build → artifact (14 days) → Jira comment + Slack DM.
Status moves to `In Review` once the PR, QA, review and build are all done.

### 4.6 Release-notes agent (manual workflow, from Pro)
Commits since the last tag → user-facing notes plus app-store "What's new" text → **draft**
GitHub release → Slack DM. Tools `Read, Glob, Grep`; model `release` (default `haiku`).

### 4.7 PM agent (scheduled workflow, new)
Not part of any ticket. Runs weekly (and by hand).
- Deterministic steps first: fetch the Jira tickets changed in the period (JQL) and the open and
  merged PRs into files, and work out the facts in code: cycle time, tickets stuck longer than N
  days in a status, PRs waiting on review.
- Then Claude (`Read, Glob, Grep`; model `pm`, default `haiku`) writes the **status report**:
  shipped, in progress, stuck and why, risks, suggested priorities.
- It's posted to Slack (DM, or a channel in the config), and optionally as a Jira comment on an
  epic.
- The PM agent **never moves tickets or routes work**. Jira statuses and the workflow do that.

---

## 5. Hand-off contracts

The workflow parses only lines that start with these exact keys. Anything else is free text.
Values outside the allowed set fall back to safe defaults (size → `M`, risk → `high`).

### 5.1 BA spec
```
[ticket-to-ship:spec]
## Summary
<one paragraph>
## Acceptance criteria
- AC1: Given … When … Then …
- AC2: …
## Out of scope
- …
## Technical notes
- Likely files: …
## Assumptions
- … (required when questions were not answered)
SIZE: S|M|L
RISK: low|high — <reason>
```
A question instead of a spec:
```
QUESTION: <one question, with 2–3 options when useful>
```

### 5.2 Dev summary (PR description)
```
## What changed
- …
## Acceptance criteria
- AC1: done — <how>
- AC2: not done — <why>
## How to test
- …
## Follow-ups
- …
```

### 5.3 QA report
```
## QA report
| Criterion | Test | Result |
|---|---|---|
| AC1 | tests/login_test.dart: "shows error on bad password" | PASS |
| AC2 | (manual reasoning) | FAIL — <what's wrong> |
## Bugs
1. <path:line> <problem> → <expected>
QA: PASS|FAIL
```

### 5.4 Review
```
VERDICT: LOOKS GOOD|NEEDS CHANGES
## Summary
## Problems
1. <path:line> …
## Worth a manual check
- …
```

---

## 6. Configuration and model routing

One file in the user's repo, written by setup: `.github/ticket-to-ship.yml` (read with `yq`,
which is preinstalled on GitHub's Ubuntu runners).

```yaml
jira:
  project: APP
  label: claude-fix
commands:
  check: tools/ci_check.sh        # Dev may run exactly this
  test: tools/run_tests.sh        # QA may run exactly this (can be the same script)
paths:
  protected: '^(\.github/|tools/ci_check\.sh|tools/run_tests\.sh|signing/)'
  tests: '^(test/|tests/|__tests__/|.*_test\.[a-z]+$|.*\.test\.[a-z]+$)'
models:                           # aliases, so new model versions are picked up automatically
  ba: haiku
  qa: sonnet
  review: sonnet
  release: haiku
  pm: haiku
  dev: { S: sonnet, M: sonnet, L: opus, risk_high: opus }
  escalate: opus                  # one retry when Dev's change fails the check
flow:
  auto_approve: [S]               # sizes that skip the "Ready for Dev" gate ([] = always gate)
  max_questions: 2
  max_rework: 1
  qa_depth: { S: light, M: full, L: full }
notify:
  slack_channel: ""               # empty = DM the user in SLACK_USER_ID
  pm_report: "0 6 * * 1"          # Mondays 06:00 UTC; "" = off
```

**Routing rule (code, not an LLM):** a `model-*` label wins → otherwise `risk_high` if RISK is
high → otherwise `dev[SIZE]`. A missing or invalid value → `dev.M`.

---

## 7. GitHub workflows

```
.github/
├─ ticket-to-ship.yml        config (§6)
├─ claude/                   prompts: ba.md, dev.md, qa.md, review.md, release.md, pm.md
├─ scripts/jira.sh           Jira helpers (get, comment, move, label, spec fetch)
└─ workflows/
   ├─ ticket.yml             ENTRY (repository_dispatch: jira-ticket) → routes by stage
   ├─ agent-ba.yml           reusable (workflow_call)
   ├─ agent-dev.yml          reusable
   ├─ agent-qa.yml           reusable
   ├─ agent-review.yml       reusable
   ├─ build.yml              reusable + push/PR (as today)
   ├─ release-notes.yml      manual
   ├─ pm-report.yml          schedule + manual
   └─ selftest.yml           manual: checks secrets, Jira project/label/statuses, Slack DM, PR permission
```

**`ticket.yml` job graph**
```
refine stage:   read → ba → post-spec ──(auto-approved S)──▶ build-stage jobs
build stage:    read → dev → [dev-escalate if check failed] → qa → [dev-rework → qa-recheck if FAIL]
                → review → build → finish (Jira In Review, Slack summary)
```
GitHub can't loop jobs, so the single allowed rework is written out as fixed extra jobs
(`dev-rework`, `qa-recheck`) that run only when needed. That keeps the limit enforced by
structure.

**Permissions per job:** agent jobs get `contents: read` (Dev and QA return a patch as an
artifact). Only the small "apply and push" jobs get `contents: write` / `pull-requests: write`,
and they run no AI. This is stricter than today, where the fix job holds write permission while
Claude runs.

**Hand-off between jobs:** artifacts (`spec.md`, `dev.patch`, `qa-report.md`, …) and job
outputs. Jira stays the durable record between stages.

---

## 8. Security and directory policy

- Each agent's exact `claude -p` command is listed in the README ("The Claude runs on the
  runner") and shown by setup for approval before anything is written.
- Tool lists name tools and exact command paths only. There's no permission-mode flag, no
  wildcard, no unrestricted shell, no settings, hooks or MCP servers.
- Ticket text, comments, specs, diffs and test output are **data**. Every prompt says so, and
  every agent's output is parsed by strict line keys, never executed.
- Guards in code: protected paths (all agents), test paths only (QA), project and label re-check
  in Jira (every stage), loop guards (§3).
- Secrets per job: the Claude token in agent jobs only; Jira/Slack/GitHub tokens in non-AI jobs
  only.
- The plugin itself stays Markdown only. All of the above is written into the user's repo from
  `reference/*.md` specs.

---

## 9. Setup and doctor changes
- Setup asks one more question: run the full ADLC, or "Dev only" (today's flow).
- It writes the config, the prompts, `jira.sh` and the workflows, and adds `tools/run_tests.sh`
  if the project has a separate test command.
- It shows all agent commands for approval.
- Jira checklist: R1–R3 and the extra statuses. With a browser the user is signed in to, Claude
  can build them (non-secret clicks only, as today).
- After the push, it runs `gh workflow run selftest.yml` and reports ✓/✗ per check. This replaces
  the old local token test.
- Doctor learns the new failure modes: stuck stage, missing R3, invalid SIZE line, the QA path
  guard, and model access (Opus not available on the plan).

---

## 10. Notifications (Slack)
One DM per meaningful event, never per step:
- 🔎 spec ready (with a "move to Ready for Dev to build" hint), or ❓ question asked
- 🛠️ build started (Dev model shown)
- 🧪 QA result (PASS / FAIL, rework started)
- 👀 review verdict
- ✅ build ready (PR + download link), or ❌ failed / needs a human
- 📊 weekly PM report

---

## 11. Cost and limits (rough)
| Ticket | Agents | Actions minutes (approx.) |
|---|---|---|
| S, auto-approved | BA (haiku) + Dev (sonnet) + light QA + review | 12–20 + build |
| M | BA + Dev (sonnet) + full QA + review | 20–35 + build |
| L / high risk | BA + Dev (opus) + full QA (+ rework) + review | 30–60 + build |

On subscription tokens, Opus uses up the usage limits fastest, so the defaults keep Opus for L,
high risk and escalations only.

---

## 12. Free vs Pro (to be decided once everything works; see §14)
| Feature | Free | Pro |
|---|---|---|
| Dev agent, check, PR, test build, Slack, Jira | ✅ | ✅ |
| Setup, doctor, self-test | ✅ | ✅ |
| BA agent + spec gate + questions | | ✅ |
| QA agent + rework loop | | ✅ |
| Review agent | | ✅ |
| Model routing by size/risk + escalation | | ✅ |
| Release notes, weekly PM report | | ✅ |

---

## 13. Build plan
Each milestone ends with a real run on a demo repo (a small throwaway app + a Jira test project).

| # | Milestone | Done when |
|---|---|---|
| M1 | Foundations: config file, `ticket.yml` stage router, Dev as a reusable agent with patch hand-off, `selftest.yml` | Today's flow works through the new structure |
| M2 | BA agent: spec contract, questions, R1/R2, labels, gate + auto-approve | A vague ticket gets a question; a clear one gets a spec and builds |
| M3 | QA agent: test-path guard, report, one rework loop | A planted bug is caught, reworked, and passes |
| M4 | Model routing + escalation + label overrides | S → sonnet, L → opus, failed check → escalated retry |
| M5 | Review + release notes ported to the new structure | Verdict on the PR; draft release created |
| M6 | PM weekly report | Report in Slack with stuck tickets |
| M7 | Setup/doctor/README/privacy updates, directory compliance check, demo video/GIF | Fresh repo set up end to end in under 15 minutes |
| M8 | Dashboard: board issue (View 1) and `/ticket-to-ship:status` (View 2), see §15 | The board shows running agents with models, and what needs a person |

---

## 14. Decisions
1. **Where to build: decided.** In the public `ticket-to-ship` repo. Everything built here is
   public and MIT-licensed. The free/Pro split in §12 is decided later, when it all works.
2. **Gate default (proposed):** auto-approve size S; M and L wait for "Ready for Dev".
3. **Slack target (proposed):** DM by default, with an optional channel in the config.
4. **`/rework` PR comments (proposed):** v1.1, after M7.
5. **Demo repo stack (proposed):** a small Node/TypeScript web app. It has the fastest CI,
   real tests, and a web build as the test artifact.

---

## 15. Dashboard (M8)

One place to see the whole pipeline: which ticket is where, which agent and model is running,
which workflow runs are active, and **where a person is needed**.

**Privacy first.** Ticket titles and PR links are private. GitHub Pages sites are public on most
plans, so the dashboard lives where the repository's own access rules apply.

**Data.** No new state store. Everything is derived on demand from what already exists:
- Jira: tickets with the label (status, labels such as `needs-info` and `size-*`, last update).
- GitHub Actions: `ticket.yml` runs. Each run is named `<KEY> · <stage>` (`run-name`), and each
  agent job carries its model in its name, e.g. `Dev (sonnet)`, so a run's in-progress job says
  which agent and model is working.
- Pull requests on `claude/<KEY>` branches (open, draft, merged).

`.github/scripts/board.py` (Python standard library only, no AI) turns these into one
`board.json` and renders it as Markdown or a self-contained HTML page.

**Where a person is needed** (rules, in this order):
| Signal | Shown as |
|---|---|
| `needs-info` label | Answer the BA's question in Jira |
| Status *Refining* with a `size-*` label and no run active | Review the spec, then move to *Ready for Dev* |
| Latest run failed and no open PR | Run failed: open the run |
| Open draft PR | QA failed: look at the PR and decide |
| Open PR (not draft) | Test the build and merge |

**View 1: the board issue.** `board.yml` rewrites one pinned issue, *ticket-to-ship board*, with
sections 🙋 Needs you · ⚙️ Running now · 📋 Waiting · ✅ Done this week · ❌ Failed, plus the
data as a hidden JSON comment. It runs when a `ticket.yml` run starts or finishes
(`workflow_run`), by hand, and on an optional schedule (`notify.board_schedule`, default off,
to save Actions minutes). No AI, no secrets beyond Jira's.

**View 2: `/ticket-to-ship:status`.** A skill. Claude reads the board issue's JSON, adds live
job details with `gh`, and shows the board in the conversation; on request it renders the HTML
page with `board.py` locally and opens it. It can ask `board.yml` to refresh first.

**View 3 (later, optional):** a GitHub Pages page from the same `board.json`, offered only for
public repositories, with a privacy warning.

