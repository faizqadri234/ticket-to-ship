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
3. **Secrets:** you run `gh secret set <NAME>` six times and paste each value at its hidden
   prompt. Claude gives you the exact list.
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
- Secrets never pass through Claude: you enter them in your own terminal with `gh secret set`.

## The second Claude Code on the runner
The installed workflow starts Claude Code on GitHub's runner, once for each labelled ticket. Setup
shows you this command and asks for your approval before writing it:

```
claude -p "$(cat .github/claude/fix-prompt.md)" \
  --allowedTools "Read,Edit,Write,Glob,Grep,Bash(tools/ci_check.sh),Bash(./tools/ci_check.sh)" \
  --disallowedTools "WebFetch,WebSearch" --max-turns 80 --output-format json
```

It can read, search and edit files in the repository checkout, and run your one check command by
its exact path. It has no other shell commands, no web access, no changed permission mode, and no
extra settings, hooks or MCP servers. Its instructions ship with the plugin
(`skills/setup/reference/fix-prompt.md`), and the workflow refuses any change to protected paths.
The plugin itself never starts Claude with permission prompts turned off.

## What this plugin runs, sends and fetches
The plugin itself is Markdown only: two skills, reference specs that Claude turns into files in
your repo, and a Slack app manifest. It contains no scripts, hooks or MCP servers, has no
telemetry, and sends nothing to the plugin's author.

**In Claude Code on your machine**
- `/ticket-to-ship:setup` reads your repository, writes the workflow files, the check script and
  Claude's rules prompt, and runs local checks: your check command, `grep`, `bash -n`, and a YAML
  parse with `ruby` or `actionlint`. It commits and pushes only when you say so.
- `/ticket-to-ship:doctor` only reads. It uses `git` and the GitHub CLI (`gh secret list`, which
  shows secret names only, `gh run list/view`, and `gh api` for repo settings).

- With your OK, setup turns on "Allow GitHub Actions to create pull requests"
  (`gh api -X PUT repos/{repo}/actions/permissions/workflow`). You enter the secrets yourself with
  `gh secret set`. Claude never sees them.

**The installed workflows, on GitHub-hosted runners**
- Fetch: the triggering Jira ticket from your Jira site (the `JIRA_BASE_URL` secret), the Claude
  Code CLI from npm (`@anthropic-ai/claude-code`), the GitHub Actions they use
  (`actions/checkout`, `actions/upload-artifact`, `slackapi/slack-github-action`), and your
  project's own toolchain.
- Send: the ticket text and your code to Anthropic, through Claude Code using your own token.
  Comments and status changes go to your Jira site. Direct messages go to your Slack user,
  through Slack's official GitHub Action. A branch, a pull request (pushed with `gh`) and a
  build artifact go to your GitHub repository.
- Each token is used only with its own service: Jira with Jira, Slack with Slack, GitHub with
  GitHub, Claude with Anthropic.
- Nothing goes anywhere else.

Full privacy policy: [PRIVACY.md](PRIVACY.md) (also at https://faizqadri234.github.io/ticket-to-ship/privacy.html).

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
