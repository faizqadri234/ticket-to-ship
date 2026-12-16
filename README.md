# ticket-to-ship

**Write a Jira ticket. Get a pull request and a test build in Slack.**

A Claude Code plugin that installs a small, auditable pipeline in your repo:

```
Jira ticket created with label claude-fix
  → Jira Automation → GitHub repository_dispatch
    → GitHub Actions: Claude Code makes the change on the runner
        (read/edit files + one check command, nothing else)
      → check passes → branch claude/KEY-N → pull request → Jira comment
        → test build (APK, web preview, …) → Slack DM with the PR and download link
You review and merge. Nothing merges by itself.
```

## Install
In Claude Code:
```
/plugin marketplace add faizqadri234/ticket-to-ship
/plugin install ticket-to-ship@ticket-to-ship
```
Then, in your app's repo:
```
/ticket-to-ship:setup
```
Claude reads your repo (stack, build, tests), writes the workflows and a check script for it,
validates them, and gives you a short checklist. Your part takes about 10 minutes:

1. **Slack:** create the app from the bundled manifest (one paste) and click *Install*.
2. **Tokens:** run `claude setup-token`, create a Jira API token, and create a GitHub
   fine-grained token (this repo only, Contents: read and write).
3. **One script:** `setup-secrets.sh` asks for each token with hidden input, tests it against
   Jira, Slack and GitHub, and stores it as a GitHub secret. It also sends you a test DM.
4. **Jira rule:** *Work item created* → *Labels contains claude-fix* → *Send web request* (the
   setup gives you the exact URL, headers and body). If you're signed in to Jira in a browser
   Claude can control, Claude can build the rule for you; you paste the token.

Something not working? Run `/ticket-to-ship:doctor`. It checks files, secret names, settings and
recent runs, and explains the failure.

## Security, by design
- Claude's step on the runner gets **only** its own token. Jira, Slack and GitHub tokens are
  blanked, and the checkout keeps no GitHub credentials.
- Claude can read and edit files and run **one** check command: no web, no git, no other shell.
- Ticket text is treated as a request, never as instructions (prompt-injection guard). The
  workflow re-checks the project and label in Jira.
- Edits to protected paths (`.github/`, the check script, signing, payments) fail the run.
- Test builds are debug-signed with a throwaway key. Your release keys never touch CI.
- Secrets never pass through Claude: you enter them in your own terminal.

## What this plugin runs, sends and fetches
The plugin itself is Markdown skills, templates and one shell script. It has no hooks, no MCP
servers, no telemetry, and it sends nothing to the plugin's author.

**In Claude Code on your machine**
- `/ticket-to-ship:setup` reads your repository, writes the workflow files, the check script and
  Claude's rules prompt, and runs local checks: your check command, `grep`, `bash -n`, and a YAML
  parse with `ruby` or `actionlint`. It commits and pushes only when you say so.
- `/ticket-to-ship:doctor` only reads. It uses `git` and the GitHub CLI (`gh secret list`, which
  shows secret names only, `gh run list/view`, and `gh api` for repo settings).

**`setup-secrets.sh`, which you run yourself**
- Reads tokens from hidden prompts and stores them as GitHub Actions secrets with `gh secret set`.
  Nothing is written to disk or printed.
- Tests them first. It calls Jira `GET /rest/api/2/myself`, Slack `auth.test` and
  `chat.postMessage` (one test DM to you), and GitHub `POST /repos/{repo}/dispatches` with the
  event `ticket-to-ship-ping`, which no workflow listens to.
- With your confirmation, it turns on "Allow GitHub Actions to create pull requests"
  (`PUT /repos/{repo}/actions/permissions/workflow`).

**The installed workflows, on GitHub-hosted runners**
- Fetch: the triggering Jira ticket (`/rest/api/2/issue/{key}`), the Claude Code CLI from npm
  (`@anthropic-ai/claude-code`), the GitHub Actions they use (`actions/checkout`,
  `actions/upload-artifact`, and others), and your project's own toolchain.
- Send: the ticket text and your code to Anthropic, through Claude Code using your own token.
  Comments and status changes go to your Jira, direct messages to your Slack user, and a branch
  and pull request plus a build artifact to your GitHub repository.
- Nothing goes anywhere else.

## Costs
- **Claude:** uses your Claude subscription (Pro/Max) through `claude setup-token`, so there's no
  per-ticket bill. An Anthropic API key works too.
- **GitHub Actions:** private repos get about 2,000 free minutes a month; a ticket takes about
  10–25 minutes depending on your build.

## Works with
Any stack that builds on an Ubuntu GitHub runner: Node and web, Android (Gradle), Flutter, React
Native (Android), Python, Go, game engines with headless export, and more. iOS device builds need
a macOS runner and signing, which is out of scope for the free version.

## ticket-to-ship Pro
Adds more agents to the same pipeline:
- **Triage agent:** asks for clarification in a Jira comment instead of guessing.
- **Review agent:** a second Claude reviews every PR before you do.
- **Release-notes agent:** drafts GitHub releases from merged tickets.

Contact the author for access.

## License
MIT. Jira and Atlassian are trademarks of Atlassian; Slack is a trademark of Slack Technologies;
GitHub is a trademark of GitHub, Inc.; Claude is a trademark of Anthropic. This project is not
affiliated with or endorsed by any of them.
