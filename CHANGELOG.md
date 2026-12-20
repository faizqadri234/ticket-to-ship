# Changelog

## 0.4.0 (2026-12-20)
- **Dashboard:** a pinned *ticket-to-ship board* issue, updated by a new `board.yml` workflow (no AI) whenever a ticket run starts or finishes: needs you, running now (agent and model), waiting, failed, done this week.
- **`/ticket-to-ship:status`:** the board in Claude Code with live job details, and an optional HTML page on your computer.
- Ticket runs are named `<KEY> · <stage>`, and each agent job shows its model, e.g. `Dev (sonnet)`.

## 0.3.0 (2026-12-20)
- **Agent pipeline:** BA (spec with acceptance criteria, size and risk, or one question in Jira), Dev, QA (tests per criterion, test files only, one automatic rework), review, plus release notes on demand and a weekly PM report in Slack.
- Stages driven by Jira statuses: refine on create or answer, build on "Ready for Dev"; small tickets can skip the approval gate.
- Model routing by size and risk, a one-time retry with a stronger model when the check fails, and per-ticket label overrides.
- One config file, `.github/ticket-to-ship.yml`. `mode: dev-only` keeps the 0.2 behaviour.
- AI jobs now have read-only repository access and hand back patches; only non-AI jobs push and post.
- New self-test workflow that checks every secret and setting. Doctor knows the new failure modes.

## 0.2.1 (2026-12-20)
- The runner's Claude Code command no longer sets a permission mode, and it grants only `Read, Edit, Write, Glob, Grep` plus the check command by its exact path (no wildcards).
- Setup shows you that command and asks for your approval before installing the workflow. The README documents it.

## 0.2.0 (2026-12-17)
- Markdown-only plugin for the Claude directory: the workflow templates and Jira helper are now reference specs that Claude writes into your repo. There are no scripts in the plugin.
- Secrets are entered with `gh secret set` (hidden prompt) instead of `setup-secrets.sh`.
- Slack messages go through Slack's official GitHub Action (`slackapi/slack-github-action@v4.1.0`) and never fail a run. Pushes use `gh auth setup-git` instead of a token in the remote URL.

## 0.1.0 (2026-12-16)
- First release: `/ticket-to-ship:setup`, `/ticket-to-ship:doctor`, workflow templates, Slack app manifest, `setup-secrets.sh`.
