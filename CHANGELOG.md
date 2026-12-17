# Changelog

## 0.2.0 (2026-12-17)
- Markdown-only plugin for the Claude directory: the workflow templates and Jira helper are now reference specs that Claude writes into your repo. There are no scripts in the plugin.
- Secrets are entered with `gh secret set` (hidden prompt) instead of `setup-secrets.sh`.
- Slack messages go through Slack's official GitHub Action (`slackapi/slack-github-action@v4.1.0`) and never fail a run. Pushes use `gh auth setup-git` instead of a token in the remote URL.

## 0.1.0 (2026-12-16)
- First release: `/ticket-to-ship:setup`, `/ticket-to-ship:doctor`, workflow templates, Slack app manifest, `setup-secrets.sh`.
