---
name: setup
description: Install the ticket-to-ship agent pipeline in the current repository. A labelled Jira ticket goes through a BA agent (spec and acceptance criteria, or a question), then a Dev agent, a QA agent, a review agent and a test build on GitHub Actions; the result is a pull request plus Slack and Jira updates. Use when the user asks to set up ticket-to-ship, Jira-to-PR automation, or AI agents (BA, Dev, QA, review) for their repo.
argument-hint: "[jira-project-key] [label]"
---

# ticket-to-ship setup

You install a proven pipeline into the user's repository and keep the developer's own work small.
Next to this SKILL.md:
- `reference/`: every file to write into the user's repo, as Markdown specs. Each has a
  placeholder table and the exact content in a fence:
  | Spec | Writes |
  |---|---|
  | `config.md` | `.github/ticket-to-ship.yml` (all settings) |
  | `helpers-t2s.md`, `helpers-jira.md` | `.github/scripts/t2s.sh`, `.github/scripts/jira.sh` |
  | `action-slack.md` | `.github/actions/slack/action.yml` |
  | `workflow-ticket.md` | `.github/workflows/ticket.yml` (entry, routes by stage) |
  | `workflow-agent-{ba,dev,qa,review}.md` | `.github/workflows/agent-*.yml` |
  | `workflow-build.md` | `.github/workflows/build.yml` |
  | `workflow-release-notes.md`, `workflow-pm-report.md`, `workflow-selftest.md` | the three manual or scheduled workflows |
  | `helpers-board.md`, `workflow-board.md` | `.github/scripts/board.py`, `.github/workflows/board.yml` (the dashboard) |
  | `prompt-{ba,dev,qa,review,release,pm}.md` | `.github/claude/*.md` |
  | `check-script.md` | `tools/ci_check.sh` |
- `assets/slack-app-manifest.yml`: the Slack app in one paste.

```
Jira ticket + label ──R1──▶ stage "refine": BA agent (read-only)
   ├─ unclear → one question in Jira (label needs-info) ──person replies──R2──▶ BA again
   └─ spec with acceptance criteria, SIZE S/M/L, RISK
        ├─ size in flow.auto_approve → builds at once
        └─ otherwise a person reviews the spec and moves the ticket to "Ready for Dev" ──R3──▶
stage "build": Dev agent (model by size/risk) → check ─fail→ one retry with a stronger model
   → QA agent (adds tests only) ─FAIL→ one Dev rework → QA again
   → pull request (draft if QA failed) → review agent + test build → Jira, PR and Slack summary
A person tests and merges. Nothing merges by itself. flow.mode: dev-only skips BA, QA and review.
```

## Hard rules
- **Never ask for, read, type, print or store a token, password or API key**: not in chat, not in
  a file, not in a browser field, even if the user offers. The user enters secrets with
  `gh secret set` (hidden input) and pastes the Jira header value themselves.
- **AI jobs stay locked down** as the specs write them: read-only repository permission
  (`contents: read`), only `CLAUDE_CODE_OAUTH_TOKEN` passed in, `persist-credentials: false`, web
  tools disallowed. Only the small non-AI jobs push, comment or message.
- **Each agent's Claude command stays exactly as tight as its spec**:
  | Agent | `--allowedTools` |
  |---|---|
  | BA, Review, Release notes, PM | `Read,Glob,Grep` |
  | Dev | `Read,Edit,Write,Glob,Grep,Bash(<commands.check>)` |
  | QA | `Read,Edit,Write,Glob,Grep,Bash(<commands.test>)` |

  Never add flags that change the permission mode or skip permission prompts, unrestricted shell
  access, wildcard grants, settings, hooks or MCP servers, and never widen a list to make a ticket
  succeed.
- `.github/`, the check and test scripts, signing and keystore files, and anything about money,
  ads or payments go in `paths.protected`.
- Test builds are debug or test-signed only. Never wire release signing keys into this pipeline.
- Do not commit or push without the user's OK.

## Steps
1. **Ask only what the repo can't tell you**, in one message:
   - the Jira project key and the label (default `claude-fix`), or take them from `$ARGUMENTS`;
   - the test build they want (APK, web build, other, or none);
   - full pipeline (BA → Dev → QA → Review) or Dev only;
   - the weekly PM report in Slack: yes or no;
   - the dashboard (a pinned *ticket-to-ship board* issue): yes or no. On a **public** repository
     say that the issue is public too, so anyone can see ticket titles and what's waiting.
2. **Inspect the repo**: stack, build and test commands, test folders and file naming, default
   branch (`git symbolic-ref refs/remotes/origin/HEAD`), existing workflows, README and CLAUDE.md,
   and the GitHub `owner/repo` (`git remote get-url origin`).
3. **Write the check command** from `reference/check-script.md`: real lint, tests and compile,
   printing `ALL CHECKS PASSED`. Add a minimal smoke check if tests are thin. Run it locally until
   it passes. If the project has a separate, faster test command, it may become `commands.test`
   (a second executable script). Make sure `.gitignore` covers everything the check and build
   produce (coverage, `dist/`, caches); otherwise the guards see those files as changes.
4. **Get approval for the agents' Claude commands.** Show the table from the hard rules with the
   real command paths filled in, and explain in two sentences: each agent is a separate Claude
   Code run on GitHub's runner for a labelled ticket; it can only read files and, for Dev and QA,
   edit files and run that one script; QA's changes outside test files fail the job. Continue only
   after the user approves.
5. **Write the files** from `reference/`, replacing every placeholder:
   - `config.md`: fill `jira.project`, `commands`, `paths.protected`, and `paths.tests` from the
     repo's real test layout. Set `flow.mode` (`adlc` or `dev-only`) and `build.enabled` and
     `build.artifact` from their answers. Keep the model and flow defaults unless the user asks.
   - The commented `# __TOOLCHAIN_SETUP__` lines in `build.yml`, `agent-dev.yml` and
     `agent-qa.yml`: the same real setup actions with caching (`actions/setup-node` + `npm ci`,
     `actions/setup-java` + Gradle cache, `subosito/flutter-action`, and so on).
   - `# __BUILD_STEPS__` in `build.yml`: the steps that produce `build.artifact`. Without a test
     build, delete those lines, the upload step and the Jira and Slack build steps, and set
     `build.enabled: false`.
   - No weekly report: delete the `schedule:` lines in `pm-report.yml` (it stays runnable by hand).
   - No dashboard: skip `board.py` and `board.yml`. With it, leave its schedule commented out
     unless the user wants a regular refresh (each run costs Actions minutes on private repos).
   - If the repo already has a build workflow, merge into it rather than adding a second one; it
     still needs the `workflow_call` trigger with the same inputs and the `artifact_url` output.
   - Make `.github/scripts/*.sh` and the check script executable (`chmod +x`, then
     `git update-index --chmod=+x` if needed).
6. **Validate**:
   - `grep -rn '__[A-Z_]*__' .github tools` finds nothing.
   - Every workflow parses: `actionlint` if installed, otherwise
     `for f in .github/workflows/*.yml .github/actions/*/action.yml .github/ticket-to-ship.yml; do ruby -ryaml -e 'YAML.load_file(ARGV[0])' "$f" && echo "$f ok"; done`.
   - `bash -n` passes for both scripts, `python3 -m py_compile .github/scripts/board.py` passes,
     and the check command passes.
7. **Commit and push** after the user's OK. The workflows must be on the default branch, because
   `repository_dispatch` only runs workflows from there.
8. **Accounts**: the only part the user does. Give one numbered checklist with real values:
   1. **Slack**: api.slack.com/apps → *Create New App → From a manifest* → paste
      `assets/slack-app-manifest.yml` → *Install to Workspace* (the user clicks Allow). Note the
      *Bot User OAuth Token* (starts with `xoxb-`) and their member ID (profile → ⋮ → *Copy member
      ID*). For a team channel instead of DMs, invite the app there and set
      `notify.slack_channel` to the channel ID.
   2. **Claude token**: they run `claude setup-token`. Opus for L, high-risk and retries needs a
      plan with Opus access; otherwise set those models to `sonnet` in the config.
   3. **Jira API token**: Atlassian account → Security → *API tokens* → *Create API token*.
   4. **Secrets**: in the repo folder, they run each line and paste the value when asked:
      - `gh secret set CLAUDE_CODE_OAUTH_TOKEN`
      - `gh secret set JIRA_BASE_URL` (their Jira site address, `https://` and no path)
      - `gh secret set JIRA_EMAIL`
      - `gh secret set JIRA_API_TOKEN`
      - `gh secret set SLACK_BOT_TOKEN`
      - `gh secret set SLACK_USER_ID`
   5. **PR permission**: with their OK, you may run
      `gh api -X PUT repos/<owner>/<repo>/actions/permissions/workflow -f default_workflow_permissions=read -F can_approve_pull_request_reviews=true`.
      Otherwise they tick *Settings → Actions → General → Allow GitHub Actions to create and
      approve pull requests*.
   6. **GitHub token for Jira**: GitHub → Settings → Developer settings → *Fine-grained tokens*,
      this repository only, *Contents: Read and write* and nothing else. It goes only into the
      Jira rules, never into GitHub secrets.
   7. **Jira board**: add the statuses that are missing (*Refining*, *Needs Info*, *Ready for
      Dev*, *In Progress*, *In Review*), or change `jira.statuses` to their board's names.
      Missing ones are skipped. A transition must exist from the current status; team-managed
      boards allow every move by default. Create the label.
   8. **Jira rules** (*Project settings → Automation → Create rule*). Each one has the same
      action, *Send web request*:
      - URL `https://api.github.com/repos/<owner>/<repo>/dispatches`, method POST;
      - headers `Accept: application/vnd.github+json`, `X-GitHub-Api-Version: 2022-11-28`, and
        `Authorization` = `Bearer ` + the fine-grained token, marked **Hidden** (the user pastes
        it);
      - body *Custom data* as in the table.

      | Rule | Trigger | Condition | Custom data |
      |---|---|---|---|
      | R1 "Refine with Claude" | Work item created | Labels contains `<label>` | `{"event_type":"jira-ticket","client_payload":{"key":"{{issue.key}}","stage":"refine"}}` |
      | R2 "Answer to Claude" (full pipeline) | Work item commented | Labels contains `needs-info` | `{"event_type":"jira-ticket","client_payload":{"key":"{{issue.key}}","stage":"refine","reason":"reply"}}` |
      | R3 "Build with Claude" (full pipeline) | Work item transitioned to *Ready for Dev* | Labels contains `<label>` | `{"event_type":"jira-ticket","client_payload":{"key":"{{issue.key}}","stage":"build"}}` |

      Dev-only needs only R1 (its refine stage builds directly).

   **If the user is signed in to Slack, Jira or GitHub in a browser you can control and asks you
   to**, you may do the non-secret clicks: create the Slack app from the manifest, create the
   label and statuses, and build the Jira rules, leaving each Authorization value for them. Ask
   before each account or settings change. Leave Allow/OAuth screens, logins and 2FA to the user.
9. **Self-test**: once the secrets are set, run `gh workflow run selftest.yml`, wait for it
   (`gh run list --workflow selftest.yml -L 1`, then `gh run view <id> --log`), and report each
   ✓ or ✗ with its fix. It checks the files, Claude (and each model), Jira login, project and
   statuses, Slack (one test DM) and the PR permission.
10. **First run**: suggest a vague ticket (to see the BA ask a question) and a clear small one
    (size S, builds straight away). Say what to expect: the spec or question in Jira, then a PR
    with QA's report and the review, a test build, and one Slack summary. If anything stays
    silent, suggest `/ticket-to-ship:doctor`. With the dashboard, run `gh workflow run board.yml`
    once to create the pinned board issue, and mention `/ticket-to-ship:status` for a live view.

## Gotchas the specs already handle (keep them)
- `jq '.is_error // true'` is wrong, because `//` treats `false` as missing. The helpers use an
  explicit if/else.
- Tokens pasted from a terminal can contain line breaks. The workflows strip whitespace.
- Jobs hand code to each other as patch artifacts, so agent jobs never need write access.
- Every comment the pipeline writes starts with `[ticket-to-ship]`. R2 runs on such a comment do
  nothing, so the rules can't loop. The pipeline never moves a ticket to *Ready for Dev* itself.
- A CI-only file whose name matches `.gitignore` is never committed, and CI then fails with "file
  not found". Give CI files names that aren't ignored.
- PRs opened by `github-actions[bot]` show a "workflow awaiting approval" run for the
  `pull_request` trigger. It's a harmless duplicate: `ticket.yml` already calls the build.
- Slack never fails a job (`continue-on-error` inside the Slack action).
