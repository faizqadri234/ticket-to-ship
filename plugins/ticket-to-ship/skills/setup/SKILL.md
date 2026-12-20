---
name: setup
description: Install the ticket-to-ship pipeline in the current repository. A Jira ticket with a label triggers Claude Code on a GitHub Actions runner, which opens a pull request; a test build follows and its link arrives by Slack DM. Use when the user asks to set up ticket-to-ship, the Jira/Claude/GitHub/Slack automation, or "automatic fixes from Jira tickets".
argument-hint: "[jira-project-key] [label]"
---

# ticket-to-ship setup

You install a proven pipeline into the user's repository and keep the developer's own work as
small as possible. These files sit next to this SKILL.md:
- `reference/`: the files to write into the user's repo. Each is a Markdown spec with the exact
  content in a fenced block and a placeholder table:
  - `workflow-claude-fix.md` → `.github/workflows/claude-fix.yml`
  - `workflow-build.md` → `.github/workflows/build.yml` (optional)
  - `jira-helpers.md` → `.github/scripts/jira.sh`
  - `fix-prompt.md` → `.github/claude/fix-prompt.md`
  - `check-script.md` → `tools/ci_check.sh`
- `assets/slack-app-manifest.yml`: the Slack app in one paste.

```
Jira: ticket created with label <LABEL> in project <KEY>
 └─ Jira Automation "Send web request" → GitHub repository_dispatch (event jira-ticket)
      └─ claude-fix.yml
           reads the ticket from Jira (re-checks project + label) → Jira "In Progress" + Slack DM
           → Claude Code CLI edits files (may only Read/Edit/Write and run ONE check command)
           → protected-path guard → check command → branch claude/<KEY-N> → PR → Jira comment
           └─ build.yml (optional): check → build → artifact → Slack DM + Jira comment
A human tests and merges. Nothing merges by itself.
```

## Hard rules
- **Never ask for, read, type, print or store a token, password or API key**: not in chat, not in
  a file, not in a browser field, even if the user offers. The user enters secrets themselves
  with `gh secret set`, which prompts with hidden input, and pastes the Jira header value
  themselves.
- On the runner, Claude's step gets only `CLAUDE_CODE_OAUTH_TOKEN`:
  - the Jira tokens are blanked for that step;
  - checkout uses `persist-credentials: false`;
  - web tools are disallowed, and Bash is limited to the single check command;
  - the GitHub token is used only in the push and PR step, and the Slack token only inside
    Slack's official action.

  Keep all of this.
- **The runner's Claude command stays exactly as tight as the spec**: `--allowedTools` lists only
  `Read,Edit,Write,Glob,Grep` and the check command by its exact path. Never add flags that
  change the permission mode or skip permission prompts, unrestricted shell access, wildcard
  grants, settings, hooks or MCP servers to it, and never widen the list to make a ticket succeed.
- The check script, `.github/`, signing/keystore files and anything about money, ads or payments
  go in the protected-path regex.
- Test builds are debug/test-signed only. Never wire release signing keys into this pipeline.
- Do not commit or push without the user's OK.

## Steps
1. **Ask only what the repo can't tell you**, in one message: the Jira project key, the trigger
   label (default `claude-fix`), and the test build they want (APK, web preview, or none). Use
   `$ARGUMENTS` if it gives the key and label.
2. **Inspect the repo**: stack, build and test commands, default branch
   (`git symbolic-ref refs/remotes/origin/HEAD`), existing workflows, README and CLAUDE.md, and
   the GitHub `owner/repo` (`git remote get-url origin`).
3. **Write the check command** from `reference/check-script.md`: real lint, tests and compile
   for this stack, printing `ALL CHECKS PASSED`. If tests are thin, add a minimal smoke check (it
   builds, the app or module loads). Run it locally until it passes.
4. **Get approval for the runner's Claude command.** Before writing `claude-fix.yml`, show the
   user the exact `claude -p … --allowedTools "…" --disallowedTools "WebFetch,WebSearch"` lines
   from the spec, with the check command filled in. Explain in one sentence that this second
   Claude Code runs on GitHub's runner for each labelled ticket, and can only read and edit files
   in the checkout and run that one command. Continue only after they approve.
5. **Write the other files** from `reference/`, replacing every placeholder in each table:
   - This includes the commented `# __TOOLCHAIN_SETUP__` and `# __BUILD_STEPS__` lines. Use real
     setup actions with caching: `actions/setup-node` + `npm ci`, `actions/setup-java` + Gradle
     cache, `subosito/flutter-action`, and so on. The fix job needs the same toolchain, because
     Claude runs the check command there.
   - Make `.github/scripts/jira.sh` and the check script executable.
   - Without a test build, skip `build.yml` and delete the `build` job in `claude-fix.yml`.
   - If the repo already has a build workflow, extend it instead of adding a second one.
6. **Validate**:
   - `grep -rn '__[A-Z_]*__' .github tools` finds nothing, including placeholders in comments.
   - The workflows parse: `actionlint` if installed, otherwise
     `for f in .github/workflows/*.yml; do ruby -ryaml -e 'YAML.load_file(ARGV[0])' "$f" && echo "$f ok"; done`.
   - `bash -n .github/scripts/jira.sh` passes, and the check command passes.
7. **Commit and push** after the user's OK. The workflows must be on the default branch, because
   `repository_dispatch` only runs workflows from there.
8. **Accounts**: the only part the user does. Give them one numbered checklist with their real
   values filled in:
   1. **Slack**: api.slack.com/apps → *Create New App → From a manifest* → paste
      `assets/slack-app-manifest.yml` → *Install to Workspace* (the user clicks Allow). Note the
      *Bot User OAuth Token* (it starts with `xoxb-`) and their member ID (Slack → profile → ⋮ →
      *Copy member ID*).
   2. **Claude token**: they run `claude setup-token` in their terminal.
   3. **Jira API token**: Atlassian account → Security → *API tokens* → *Create API token*.
   4. **Secrets**: in the repo folder, they run each line below and paste the value when `gh`
      asks (hidden input):
      - `gh secret set CLAUDE_CODE_OAUTH_TOKEN`
      - `gh secret set JIRA_BASE_URL` (`https://<site>.atlassian.net`)
      - `gh secret set JIRA_EMAIL`
      - `gh secret set JIRA_API_TOKEN`
      - `gh secret set SLACK_BOT_TOKEN`
      - `gh secret set SLACK_USER_ID`
   5. **PR permission**: with their OK, you may run
      `gh api -X PUT repos/<owner>/<repo>/actions/permissions/workflow -f default_workflow_permissions=read -F can_approve_pull_request_reviews=true`.
      Otherwise they tick *Settings → Actions → General → Allow GitHub Actions to create and
      approve pull requests*.
   6. **GitHub token for Jira**: GitHub → Settings → Developer settings → *Fine-grained tokens*,
      for this repository only, with *Contents: Read and write* and nothing else. It goes only
      into the Jira rule below, never into GitHub secrets.
   7. **Jira rule**: create the label, then *Project settings → Automation → Create rule*:
      - Trigger: *Work item created*.
      - Condition: *Work item fields condition*, **Labels** *contains any of* `<label>`.
      - Action: *Send web request*:
        - URL: `https://api.github.com/repos/<owner>/<repo>/dispatches`, method POST.
        - Headers: `Accept: application/vnd.github+json`,
          `X-GitHub-Api-Version: 2022-11-28`, and `Authorization` = `Bearer ` + the fine-grained
          token, marked **Hidden**. The user pastes the token.
        - Body (*Custom data*):
          `{"event_type":"jira-ticket","client_payload":{"key":"{{issue.key}}"}}`
      - Name it "Send to Claude" and turn it on.
      - Optional: add *In Progress* and *In Review* statuses to the board.

   **If the user is signed in to Slack, Jira or GitHub in a browser you can control and asks you
   to**, you may do the non-secret clicks yourself: create the Slack app from the manifest,
   create the label, and build the Jira rule, leaving the Authorization value for them. Ask
   before each account or settings change. Leave Allow/OAuth screens, logins and 2FA to the user.
9. **First run**: suggest a small test ticket ("Change the text on the About screen to …") and
   say which DMs to expect: started, then build ready with the PR (or no changes, or failed). If
   anything stays silent, suggest `/ticket-to-ship:doctor`.

## Gotchas the specs already handle (keep them)
- `jq '.is_error // true'` is wrong, because `//` treats `false` as missing. The spec uses an
  explicit if/else.
- Tokens pasted from a terminal can contain line breaks. The workflow strips whitespace.
- A CI-only file whose name matches a `.gitignore` rule is silently never committed, and CI then
  fails with "file not found". Give CI files names that are not ignored.
- PRs opened by `github-actions[bot]` show a "workflow awaiting approval" run for the
  `pull_request` trigger. It's a harmless duplicate: the fix workflow already calls the build.
- Slack steps use `continue-on-error`, so a Slack problem never fails a fix or a build.
- Pushes that only touch automation or docs are excluded from the build with `paths-ignore`.
