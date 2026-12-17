---
name: doctor
description: Check a ticket-to-ship installation and explain what is broken. Covers the workflow files, the secret names, the GitHub Actions settings, recent runs and their errors. Use when tickets don't trigger anything, Slack stays silent, or a ticket-to-ship run fails.
argument-hint: "[ticket-key]"
---

# ticket-to-ship doctor

Diagnose and explain; change nothing without the user's OK. Never print, request or handle secret
values. Only check secret *names*.

Run the checks below and report a short table (check, ✓ or ✗, what to do), then the single most
likely cause first. Use `gh` if it's installed and logged in. If it isn't, say which checks were
skipped and how to install it (`brew install gh`, then `gh auth login`).

1. **Files**: `.github/workflows/claude-fix.yml`, `.github/scripts/jira.sh` (executable),
   `.github/claude/fix-prompt.md`, the check command the workflow names, and `build.yml` if the
   fix workflow calls it. `grep -rn '__[A-Z_]*__' .github tools` must find nothing.
2. **Default branch**: the workflow must be on the default branch on GitHub
   (`git ls-remote origin` / `gh api repos/{owner}/{repo}/contents/.github/workflows/claude-fix.yml`),
   because `repository_dispatch` only runs from there. A local-only or feature-branch copy never
   triggers.
3. **Secrets present** (names only):
   `gh secret list` must include `CLAUDE_CODE_OAUTH_TOKEN`, `JIRA_BASE_URL`, `JIRA_EMAIL`,
   `JIRA_API_TOKEN`, `SLACK_BOT_TOKEN` and `SLACK_USER_ID`. If any are missing or suspect, the user
   re-enters it with `gh secret set <NAME>` (it prompts with hidden input).
4. **Actions settings**: `gh api repos/{owner}/{repo}/actions/permissions/workflow`.
   `can_approve_pull_request_reviews` must be true, otherwise you get a branch link instead of a PR.
5. **Recent runs**:
   `gh run list --workflow claude-fix.yml -L 5` and `gh run list --workflow build.yml -L 5`.
   For a failed run, `gh run view <id> --log-failed`, and map the error:
   | Log says | Meaning / fix |
   |---|---|
   | no runs at all after a ticket | The Jira rule didn't fire or was refused: check the rule's audit log. **403 "Resource not accessible by personal access token"**: the fine-grained token needs Contents: Read and write on this repo. Also check the label was set *at creation* and the rule's project scope. |
   | `Unexpected ticket key` / `is not a … ticket with the … label` | The project key or label in the workflow doesn't match the ticket. |
   | Claude step: invalid token / 401 | The user creates a new Claude token and re-enters `CLAUDE_CODE_OAUTH_TOKEN`. |
   | `Claude changed protected files` | The ticket asked for CI, signing or protected changes. Working as designed. |
   | `Could not open a PR` | Turn on Actions PR permission (check 4). |
   | A "Slack:" step shows a warning (`invalid_auth`, `channel_not_found`, `not_in_channel`) | Wrong bot token, wrong member ID, or the Slack app isn't installed. Slack steps never fail the run. |
   | `No '<status>' transition` | Only informational: the board has no such status. |
6. **Ticket** (if `$ARGUMENTS` names one): find runs whose title or logs mention it, and say
   where that ticket's run stopped.

End with the fix steps in order. Offer to make the file fixes. Leave the account and secret
fixes to the user.
