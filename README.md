# ticket-to-ship

**Write a Jira ticket. AI agents turn it into a spec, code, tests, a review and a test build.**

A Claude Code plugin that installs a small, auditable agent pipeline in your repo, running on
GitHub Actions:

```
Jira ticket + label
  → BA agent: acceptance criteria, size and risk, or one clarifying question in Jira
  → (you approve the spec by moving the ticket to "Ready for Dev"; small tickets go straight on)
  → Dev agent: makes the change (Sonnet or Opus, picked by size and risk) → your check must pass
  → QA agent: writes tests for each acceptance criterion; on a failure, Dev reworks once
  → pull request → review agent comments → test build (APK, web build, …)
  → one summary in Jira, on the PR and in Slack
You test and merge. Nothing merges by itself.
Also: release notes on demand, a weekly PM status report in Slack, and a live dashboard.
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
Claude reads your repo (stack, build, tests), writes the workflows, prompts, config and a check
script for it, validates them, and gives you a short checklist. Your part takes about 15 minutes:

1. **Slack:** create the app from the bundled manifest (one paste) and click *Install*.
2. **Tokens:** run `claude setup-token`, create a Jira API token, and create a GitHub
   fine-grained token (this repo only, Contents: read and write).
3. **Secrets:** run `gh secret set <NAME>` six times and paste each value at its hidden prompt.
4. **Jira:** add the statuses (Refining, Needs Info, Ready for Dev, In Progress, In Review) and
   three automation rules (created, answered, moved to Ready for Dev). Setup gives you the exact
   URL, headers and bodies. If you're signed in to Jira in a browser Claude can control, Claude
   can build them for you; you paste the token.
5. **Self-test:** setup runs a workflow that checks every secret and setting and sends you a test
   Slack message.

Something not working? Run `/ticket-to-ship:doctor`.

## Dashboard
- **Board issue:** a pinned GitHub issue, *ticket-to-ship board*, kept up to date by a small
  workflow (no AI) whenever a ticket run starts or finishes: 🙋 needs you, ⚙️ running now (with
  the agent and model), 📋 waiting, ❌ failed, ✅ done this week. It's as private as your
  repository, and works on your phone.
- **`/ticket-to-ship:status`** in Claude Code: the same board with live job details, and a visual
  HTML version on your computer (`/ticket-to-ship:status html`).

## Settings
Everything lives in one file in your repo, `.github/ticket-to-ship.yml`:
- **Models per agent** (aliases, so new model versions are picked up automatically). Defaults: BA
  `haiku`; QA and review `sonnet`; Dev `sonnet` for S and M, `opus` for L or high risk; one retry
  with `opus` when a change fails the check. A Jira label `model-opus` or `model-sonnet` overrides
  the choice for one ticket.
- **Flow:** which sizes skip the approval gate (default: S), how many questions the BA may ask
  (2), how many automatic reworks (1), QA depth per size, or `mode: dev-only` for just the Dev
  agent.
- **Paths:** what no agent may touch, and where tests live (QA may change only those).
- **Notifications:** your Slack DM, or a team channel.

## Security, by design
- **Every agent is a separate, locked-down run.** AI jobs have read-only access to the
  repository and get only the Claude token. They hand their changes back as patches; small jobs
  with no AI push the branch, open the PR and post to Jira and Slack.
- Each agent has an exact tool list (below): no web, no git, no shell except one named script.
- Ticket text, specs, diffs and test output are treated as data, never as instructions
  (prompt-injection guard). Every run re-checks the project and label in Jira.
- Guards in code: changes to protected paths (`.github/`, the check script, signing, payments)
  fail the run, and QA changes outside test files fail the run.
- Loop guards: the pipeline's own Jira comments never re-trigger it, and reworks and retries are
  capped.
- Test builds are debug-signed. Your release keys never touch CI.
- Secrets never pass through Claude: you enter them in your own terminal with `gh secret set`.

## The Claude runs on the runner
The workflows start Claude Code on GitHub's runner, one run per agent. Setup shows you these and
asks for your approval before writing them:

| Agent | When | Allowed tools |
|---|---|---|
| BA | ticket created or answered | `Read,Glob,Grep` |
| Dev | spec approved | `Read,Edit,Write,Glob,Grep,Bash(tools/ci_check.sh)` |
| QA | after Dev | `Read,Edit,Write,Glob,Grep,Bash(<your test script>)` (test files only) |
| Review | after the PR | `Read,Glob,Grep` |
| Release notes | by hand | `Read,Glob,Grep` |
| PM report | weekly | `Read,Glob,Grep` |

Each is started as
`claude -p "$(cat .github/claude/<agent>.md)" --model <model> --allowedTools "<list>" --disallowedTools "WebFetch,WebSearch,…" --max-turns <n> --output-format json`.
None of them has a changed permission mode, wildcard grants, or extra settings, hooks or MCP
servers. Their instructions ship with the plugin (`skills/setup/reference/prompt-*.md`). The
plugin itself never starts Claude with permission prompts turned off.

## What this plugin runs, sends and fetches
The plugin itself is Markdown only: three skills, reference specs that Claude turns into files in
your repo, and a Slack app manifest. It contains no scripts, hooks or MCP servers, has no
telemetry, and sends nothing to the plugin's author.

**In Claude Code on your machine**
- `/ticket-to-ship:setup` reads your repository, writes the workflows, prompts, config, helper
  scripts and check script, and runs local checks: your check command, `grep`, `bash -n`, and a
  YAML parse with `ruby` or `actionlint`. It commits and pushes only when you say so. With your OK
  it turns on "Allow GitHub Actions to create pull requests"
  (`gh api -X PUT repos/{repo}/actions/permissions/workflow`) and runs the self-test workflow
  (`gh workflow run`).
- `/ticket-to-ship:status` only reads: the board issue and live runs, with `gh`; the optional
  HTML page is written to a temporary folder on your computer.
- `/ticket-to-ship:doctor` only reads. It uses `git` and the GitHub CLI (`gh secret list`, which
  shows secret names only, `gh run list/view`, and `gh api` for repo settings).

**The installed workflows, on GitHub-hosted runners**
- Fetch: the ticket and its comments from your Jira site (the `JIRA_BASE_URL` secret); for the
  weekly report, your project's tickets updated that week and your repo's pull requests; the
  Claude Code CLI from npm (`@anthropic-ai/claude-code`); the GitHub Actions they use
  (`actions/checkout`, `actions/upload-artifact`, `actions/download-artifact`,
  `slackapi/slack-github-action`); and your project's own toolchain.
- Send: the ticket text and your code to Anthropic, through Claude Code using your own token.
  Specs, questions, comments, labels and status changes go to your Jira site. Messages go to your
  Slack user or channel, through Slack's official GitHub Action. A branch, a pull request with
  comments, build artifacts, draft releases and the board issue go to your GitHub repository.
- Each token is used only with its own service: Jira with Jira, Slack with Slack, GitHub with
  GitHub, Claude with Anthropic.
- Nothing goes anywhere else.

Full privacy policy: [PRIVACY.md](PRIVACY.md) (also at https://faizqadri234.github.io/ticket-to-ship/privacy.html).

## Costs
- **Claude:** uses your Claude subscription (Pro/Max) through `claude setup-token`, so there's no
  per-ticket bill; it counts against your usage limits, and Opus uses them fastest. An Anthropic
  API key works too.
- **GitHub Actions:** private repos get about 2,000 free minutes a month. Rough guide per ticket:
  S 12–20 minutes, M 20–35, L 30–60, plus your build.

## Works with
Any stack that builds on an Ubuntu GitHub runner: Node and web, Android (Gradle), Flutter, React
Native (Android), Python, Go, game engines with headless export, and more. iOS device builds need
a macOS runner and signing, which is out of scope.

## How it's built
`kit/` holds the real files the setup writes (workflows, helpers, prompts, config);
`ruby kit/build-reference.rb` turns them into the Markdown specs the plugin ships. The design is
in [docs/DESIGN.md](docs/DESIGN.md).

## License
MIT. Jira and Atlassian are trademarks of Atlassian; Slack is a trademark of Slack Technologies;
GitHub is a trademark of GitHub, Inc.; Claude is a trademark of Anthropic. This project is not
affiliated with or endorsed by any of them.
