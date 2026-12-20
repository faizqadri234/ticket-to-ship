---
name: doctor
description: Check a ticket-to-ship installation and explain what is broken. Covers the files and config, secret names, GitHub Actions settings, Jira rules, and recent runs of every agent with their errors. Use when tickets don't trigger anything, a ticket is stuck in a stage, Slack stays silent, or a ticket-to-ship run fails.
argument-hint: "[ticket-key]"
---

# ticket-to-ship doctor

Diagnose and explain; change nothing without the user's OK. Never print, request or handle secret
values. Only check secret *names*.

Run the checks below and report a short table (check, ✓ or ✗, what to do), then the single most
likely cause first. Use `gh` if it's installed and logged in; if not, say which checks were
skipped and how to install it (`brew install gh`, then `gh auth login`).

1. **Files**: `.github/ticket-to-ship.yml`, `.github/scripts/t2s.sh` and `jira.sh` (executable),
   `.github/actions/slack/action.yml`, `.github/workflows/ticket.yml`, `agent-ba.yml`,
   `agent-dev.yml`, `agent-qa.yml`, `agent-review.yml`, `build.yml`, the prompts in
   `.github/claude/`, and the scripts named in `commands.check` and `commands.test` (executable).
   With the dashboard: `.github/scripts/board.py` and `.github/workflows/board.yml`.
   `grep -rn '__[A-Z_]*__' .github tools` must find nothing. An old install has
   `claude-fix.yml` instead: offer to re-run `/ticket-to-ship:setup`.
2. **Self-test**: suggest `gh workflow run selftest.yml` and read its log. It checks the Claude
   token and models, the Jira login, project and statuses, Slack, and the PR permission in one go.
3. **Default branch**: the workflows must be on the default branch on GitHub
   (`gh api repos/{owner}/{repo}/contents/.github/workflows/ticket.yml`), because
   `repository_dispatch` only runs from there.
4. **Secrets present** (names only): `gh secret list` must include `CLAUDE_CODE_OAUTH_TOKEN`,
   `JIRA_BASE_URL`, `JIRA_EMAIL`, `JIRA_API_TOKEN`, `SLACK_BOT_TOKEN` and `SLACK_USER_ID`. The
   user re-enters a missing or suspect one with `gh secret set <NAME>`.
5. **Actions settings**: `gh api repos/{owner}/{repo}/actions/permissions/workflow` must show
   `can_approve_pull_request_reviews: true`.
6. **Jira rules**: ask the user to check each rule's *Audit log* (R1 on create, R2 on comment for
   `needs-info` tickets, R3 on the move to *Ready for Dev*). A ticket stuck after the spec usually
   means R3 is missing or its status name differs from `jira.statuses.ready`.
7. **Recent runs**: `gh run list --workflow ticket.yml -L 10`. For a failed run,
   `gh run view <id> --log-failed`, and map the error:
   | Log says | Meaning / fix |
   |---|---|
   | no runs at all after a ticket | A Jira rule didn't fire or was refused (its audit log). **403 "Resource not accessible by personal access token"**: the fine-grained token needs Contents: Read and write on this repo. |
   | `is not a … ticket key` / `has no '…' label` (notice, run green) | The project key or label in the config doesn't match the ticket. |
   | `Newest comment … is the pipeline's own` (notice) | The loop guard working as designed. |
   | `Invalid model` / Claude 401 / model not available | Wrong model alias in the config, an expired token (re-run `claude setup-token`, re-enter the secret), or the plan has no Opus: set those models to `sonnet`. |
   | `The BA answer had neither a spec nor a question` | The BA's output didn't follow the format; re-run the ticket. Several in a row: use `sonnet` for `models.ba`. |
   | `Changed protected files` | The ticket asked for CI, signing or protected changes. Working as designed. |
   | `QA may change test files only` | QA edited app code, or the check left build output that isn't in `.gitignore`. Fix `paths.tests` or `.gitignore`. |
   | `still failed the check after a retry` | The change didn't pass the check twice. A person takes over; the log tail is on the ticket. |
   | `Could not apply …` | A patch didn't apply (the default branch moved mid-run). Re-run the build stage. |
   | `Could not open the pull request` | Turn on the Actions PR permission (check 5). |
   | A Slack step warning (`invalid_auth`, `channel_not_found`, `not_in_channel`) | Wrong bot token or member ID, or the app isn't installed or invited to the channel. Slack never fails a run. |
   | `No '<status>' transition` | Informational: the board has no such status or move. |
   | Board issue never appears or stays old (`board.yml` runs) | `board.yml` must be on the default branch; `workflow_run` names the workflow `ticket-to-ship`. Run it by hand once. "Resource not accessible" means the workflow lacks `issues: write`. |
8. **Ticket** (if `$ARGUMENTS` names one): find its runs (`gh run list --workflow ticket.yml`,
   matching the run title or logs), and say which stage and job it stopped in.

End with the fix steps in order. Offer to make the file fixes. Leave the account and secret
fixes to the user.
