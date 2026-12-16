---
name: setup
description: Install the ticket-to-ship pipeline in the current repository. A Jira ticket with a label triggers Claude Code on a GitHub Actions runner, which opens a pull request; a test build follows and its link arrives by Slack DM. Use when the user asks to set up ticket-to-ship, the Jira/Claude/GitHub/Slack automation, or "automatic fixes from Jira tickets".
argument-hint: "[jira-project-key] [label]"
---

# ticket-to-ship setup

You install a proven pipeline into the user's repo and keep the developer's own work as small as
possible. These files sit next to this SKILL.md:
- `templates/`: generic workflows, notify script, Claude's rules prompt and check script, with
  `__PLACEHOLDERS__`.
- `assets/slack-app-manifest.yml`: the Slack app in one paste.
- `scripts/setup-secrets.sh`: the user runs it to store and test every secret.

```
Jira: ticket created with label <LABEL> in project <KEY>
 └─ Jira Automation "Send web request" → POST https://api.github.com/repos/<owner>/<repo>/dispatches
      {"event_type":"jira-ticket","client_payload":{"key":"{{issue.key}}"}}
      └─ .github/workflows/claude-fix.yml
           reads the ticket from Jira (re-checks project + label), DMs "started"
           → Claude Code CLI edits files (may only Read/Edit/Write and run ONE check command)
           → protected-path guard → check command → branch claude/<KEY-N> → PR → Jira comment
           └─ .github/workflows/build.yml (optional): check → build → artifact → Slack DM + Jira comment
A human tests and merges. Nothing merges by itself.
```

## Hard rules
- **Never ask for, read, type, print or store a token, password or API key**, not even into a
  browser field, and not even if the user offers. Secrets go in through `scripts/setup-secrets.sh`,
  which the user runs in their own terminal, and the Jira header value is pasted by the user.
- On the runner, Claude's step gets only `CLAUDE_CODE_OAUTH_TOKEN`. Jira, Slack and GitHub tokens
  are blanked for that step, checkout uses `persist-credentials: false`, web tools are disallowed,
  and Bash is limited to the single check command. Keep all of this.
- The check script, `.github/`, signing/keystore files and anything about money, ads or payments
  go in the protected-path regex.
- Test builds are debug/test-signed only. Never wire release signing keys into this pipeline.
- Do not commit or push without the user's OK.

## Steps
1. **Ask only what the repo can't tell you**, in one message: the Jira project key, the trigger
   label (default `claude-fix`), and the test build they want (APK, web preview, iOS simulator
   build, or none). Use `$ARGUMENTS` if it gives the key and label.
2. **Inspect the repo**: stack, build and test commands, default branch
   (`git symbolic-ref refs/remotes/origin/HEAD`), existing workflows, README and CLAUDE.md, and
   the GitHub `owner/repo` (`git remote get-url origin`).
3. **Write the check command** from `templates/tools/ci_check.sh`: real lint, tests and compile
   for this stack. Keep it fast (under about 2 minutes), non-interactive, exiting non-zero on
   failure and printing `ALL CHECKS PASSED`. If tests are thin, add a minimal smoke check (it
   builds, the app or module loads). Run it locally until it passes.
4. **Install the templates** and replace every `__PLACEHOLDER__`, including the ones inside
   comments:
   - `.github/workflows/claude-fix.yml`, `.github/scripts/notify.sh` (`chmod +x`),
     `.github/claude/fix-prompt.md`, and `.github/workflows/build.yml` if they want a build.
     Without a build, delete the `build` job and uncomment the `slack_dm` line in the PR step.
   - `# __TOOLCHAIN_SETUP__` / `# __BUILD_STEPS__`: real setup actions, with caching, for this
     stack (`actions/setup-node` + `npm ci`, `actions/setup-java` + Gradle cache,
     `subosito/flutter-action`, …). The fix job needs the same toolchain, because Claude runs the
     check command there.
   - Fill `fix-prompt.md` with project rules: code style, where strings and assets live, and what
     can't be done on a Linux runner (to be listed as follow-ups).
   - If the repo already has a build workflow, extend it instead of adding a second one: add
     `workflow_call` with the inputs `ref, jira_key, title, pr_url` and the Slack/Jira steps.
5. **Validate**:
   - `grep -rn '__[A-Z_]*__' .github tools` finds nothing.
   - The workflows parse: `actionlint` if installed, otherwise
     `for f in .github/workflows/*.yml; do ruby -ryaml -e 'YAML.load_file(ARGV[0])' "$f" && echo "$f ok"; done`.
   - `bash -n .github/scripts/notify.sh` passes, and the check command passes.
6. **Commit and push** after the user's OK. The workflows must be on the default branch, because
   `repository_dispatch` only runs workflows from there.
7. **Accounts** (the only part the user has to do), as one numbered checklist with their real
   values filled in:
   1. Slack: api.slack.com/apps → **Create New App → From a manifest** → paste
      `assets/slack-app-manifest.yml` → **Install to Workspace** (the user clicks Allow).
   2. Tokens: `claude setup-token`; a Jira API token
      (id.atlassian.com/manage-profile/security/api-tokens); a GitHub fine-grained token for
      only this repo with **Contents: Read and write**.
   3. Run, in their own terminal:
      `bash <this skill's folder>/scripts/setup-secrets.sh <owner/repo>`. Give them the absolute
      path. It tests and stores the six secrets, turns on "Actions can create pull requests",
      sends a test Slack DM and tests the fine-grained token.
   4. Jira: create the label, then **Project settings → Automation → Create rule**:
      - Trigger: *Work item created*.
      - Condition: *Work item fields condition*, **Labels** *contains any of* `<label>`.
      - Action: *Send web request*:
        - URL: `https://api.github.com/repos/<owner>/<repo>/dispatches`, method POST.
        - Headers: `Accept: application/vnd.github+json`,
          `X-GitHub-Api-Version: 2022-11-28`, and `Authorization: Bearer <token>`, marked
          **Hidden**. The user pastes the token.
        - Body (Custom data): `{"event_type":"jira-ticket","client_payload":{"key":"{{issue.key}}"}}`
      - Name it "Send to Claude" and turn it on.
      - Optional: add *In Progress* and *In Review* statuses to the board.

   **If the user is signed in to Slack, Jira or GitHub in a browser you can control and asks you
   to do it**, you may do the non-secret clicks yourself: create the Slack app from the manifest,
   create the label and build the Jira rule. Leave the Authorization header value empty for them
   to paste. Ask before each account or settings change. Leave "Allow" (OAuth) screens, logins and
   2FA to the user.
8. **First run**: suggest a small test ticket ("Change the text on the About screen to …") and
   say which DMs to expect: started, then build ready with the PR (or no changes, or failed). Then
   suggest `/ticket-to-ship:doctor` if anything stays silent.

## Gotchas the templates already handle (keep them)
- `jq '.is_error // true'` is wrong, because `//` treats `false` as missing. The template uses an
  explicit if/else.
- Tokens pasted from a terminal can contain line breaks. The workflow strips whitespace.
- A CI-only file whose name matches a `.gitignore` rule is silently never committed, and CI then
  fails with "file not found". Give CI files names that are not ignored.
- PRs opened by `github-actions[bot]` show a "workflow awaiting approval" run for the
  `pull_request` trigger. It's a harmless duplicate: the fix workflow already calls the build.
- Pushes that only touch automation or docs are excluded from the build with `paths-ignore`.
