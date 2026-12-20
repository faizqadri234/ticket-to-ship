# ticket-to-ship: Privacy Policy

Effective date: 20 December 2026 · Web version: https://faizqadri234.github.io/ticket-to-ship/privacy.html

This policy covers **ticket-to-ship**, a Claude Code plugin by **Muhammad Faiz** ("we", "us"). It
also covers the GitHub Actions workflows the plugin helps you install in your own repository.

## 1. Summary
- **We collect nothing.** We run no servers, receive no data, use no analytics or telemetry, and
  have no access to your accounts, code, tickets or tokens.
- The plugin is Markdown instructions for Claude Code. It contains no executable code, no hooks
  and no MCP servers.
- Everything the pipeline does happens in **your** Claude Code, **your** GitHub repository and
  **your** Jira and Slack workspaces, with **your** credentials.

## 2. What the plugin does on your computer
When you run `/ticket-to-ship:setup`, `/ticket-to-ship:doctor` or `/ticket-to-ship:status`, Claude Code, with the
permissions you grant it:
- reads files in your repository and writes the workflow files, the agent prompts, the config,
  the helper scripts and the check script;
- runs local commands such as your check command, `git`, and the GitHub CLI (`gh`) to read
  settings, list secret *names* (never values) and, with your OK, turn on the "Allow GitHub
  Actions to create pull requests" setting.

You enter secrets yourself with `gh secret set`. Claude never sees them, and the plugin never
asks for them.

## 3. What the installed workflows do (in your GitHub Actions)
When a Jira ticket with your trigger label is created, answered or approved, the agent
workflows (BA, Dev, QA, review), and on demand or weekly the release-notes and PM-report
workflows:

| Data | Read from | Sent to | Why |
|---|---|---|---|
| Ticket key, title, description and comments (may contain names or emails if you write them there) | Your Jira site | Anthropic, through Claude Code with your token | So the agents can write the spec, the change, tests and a review |
| For the weekly report: titles, statuses, labels and dates of your project's tickets updated that week, and your repository's pull requests | Your Jira site and GitHub repository | Anthropic, through Claude Code with your token | So the PM agent can summarise progress |
| Commit messages since the last release (only when you run release notes) | Your GitHub repository | Anthropic, through Claude Code with your token | To draft release notes |
| Your source code | Your GitHub repository | Anthropic, through Claude Code with your token | So Claude can make the change |
| Specs, questions, labels, status changes, comments with run and PR links | The workflow | Your Jira site | To show progress on the ticket |
| Short status messages with links, and the weekly report | The workflow | Your own Slack user (direct message) or the channel you configure, through Slack's official GitHub Action | To notify you |
| Branch, pull request with QA and review comments, build artifact, draft release | The workflow | Your GitHub repository | For you to review and test |
| Ticket keys, titles, statuses and links, in one pinned board issue (if you turn on the dashboard) | Your Jira site and GitHub repository | Your GitHub repository | To show the pipeline's progress in one place |

Each credential is used only with its own service: the Jira token with your Jira site, the Slack
token with Slack, the GitHub token with GitHub, and the Claude token with Anthropic. Nothing is
sent to us or to anyone else.

## 4. Third-party services
Your use of Anthropic (Claude), Atlassian (Jira), Slack and GitHub is governed by their own
terms and privacy policies, under your own accounts. Build artifacts are kept by GitHub for 14
days, or as configured in your workflow.

## 5. Retention
We retain nothing, because we receive nothing. Data in your Jira, Slack and GitHub stays there
under your control. Delete the workflow files and the repository secrets to stop the pipeline
completely.

## 6. Children
ticket-to-ship is a developer tool and is not intended for anyone under 18.

## 7. Changes
If this policy changes, we will update this document and the effective date above.

## 8. Contact
Muhammad Faiz · faizqadri234@gmail.com
