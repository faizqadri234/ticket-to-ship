# `.github/workflows/selftest.yml`

Manual self-test of every secret and setting. Write it unchanged; setup runs it after the push.

No placeholders.

Write everything inside the fence below to `.github/workflows/selftest.yml`, exactly.

````yaml
name: ticket-to-ship self-test

# By hand after setup: checks every secret and setting the pipeline needs, without changing
# anything except one Slack test message. Each check prints ✓ or ✗ with the fix.
on:
  workflow_dispatch:

permissions:
  contents: read

jobs:
  selftest:
    runs-on: ubuntu-latest
    timeout-minutes: 15
    steps:
      - uses: actions/checkout@v6
        with:
          persist-credentials: false

      - name: Files and config
        run: |
          source .github/scripts/t2s.sh
          fail=0
          ok() { echo "✓ $1"; }; bad() { echo "✗ $1"; echo "::error::$1"; fail=1; }
          for f in .github/ticket-to-ship.yml .github/scripts/jira.sh .github/claude/dev.md .github/workflows/ticket.yml; do
            [ -f "$f" ] && ok "$f" || bad "$f is missing: run /ticket-to-ship:setup again"
          done
          grep -rlE '__[A-Z_]+__' .github/ticket-to-ship.yml .github/claude .github/workflows 2>/dev/null \
            | sed 's/^/✗ placeholder left in /' | grep . && fail=1
          [[ "$(cfg '.jira.project')" =~ ^[A-Z][A-Z0-9]+$ ]] && ok "jira.project = $(cfg '.jira.project')" || bad "jira.project is not a Jira project key"
          for c in check test; do
            p=$(cfg ".commands.$c" "$(cfg '.commands.check')")
            safe_cmd_path "$p" && ok "commands.$c = $p" || bad "commands.$c ($p) is not an executable script (chmod +x it)"
          done
          for m in ba qa review release pm escalate dev.S dev.M dev.L dev.risk_high; do
            v=$(cfg ".models.$m"); [ -z "$v" ] || model_ok "$v" || bad "models.$m = '$v' is not a model alias"
          done
          exit $fail

      - name: Claude token
        env:
          CLAUDE_CODE_OAUTH_TOKEN: ${{ secrets.CLAUDE_CODE_OAUTH_TOKEN }}
        run: |
          source .github/scripts/t2s.sh
          [ -n "$CLAUDE_CODE_OAUTH_TOKEN" ] || { echo "✗ CLAUDE_CODE_OAUTH_TOKEN is missing: run 'claude setup-token', then gh secret set CLAUDE_CODE_OAUTH_TOKEN"; exit 1; }
          npm install -g @anthropic-ai/claude-code >/dev/null 2>&1
          claude_token
          for m in $(cfg_model '.models.ba' haiku) $(cfg_model '.models.dev.M' sonnet) $(cfg_model '.models.escalate' opus); do
            claude -p "Reply with the single word: ok" --model "$m" --allowedTools "Read" --disallowedTools "Bash,Edit,Write,WebFetch,WebSearch" --max-turns 1 --output-format json > "$RUNNER_TEMP/t.json" 2>&1 || true
            if [ "$(jq -r 'if .is_error == false then "ok" else "error" end' "$RUNNER_TEMP/t.json" 2>/dev/null)" = "ok" ]; then echo "✓ Claude answers with model $m"
            else echo "✗ Claude with model $m failed: $(jq -r '.result // empty' "$RUNNER_TEMP/t.json" 2>/dev/null | head -c 300)"; echo "::error::Claude token or model '$m' does not work"; fail=1; fi
          done
          exit ${fail:-0}

      - name: Jira
        env:
          JIRA_BASE_URL: ${{ secrets.JIRA_BASE_URL }}
          JIRA_EMAIL: ${{ secrets.JIRA_EMAIL }}
          JIRA_API_TOKEN: ${{ secrets.JIRA_API_TOKEN }}
        run: |
          source .github/scripts/t2s.sh
          source .github/scripts/jira.sh
          for s in JIRA_BASE_URL JIRA_EMAIL JIRA_API_TOKEN; do
            [ -n "${!s}" ] || { echo "✗ secret $s is missing"; exit 1; }
          done
          JIRA_BASE_URL="${JIRA_BASE_URL%/}"
          [[ "$JIRA_BASE_URL" =~ ^https://[A-Za-z0-9.-]+$ ]] || { echo "✗ JIRA_BASE_URL must be your Jira site address: https:// and the site name, with no path"; exit 1; }
          me=$(_jira GET "3/myself") || { echo "✗ Jira rejected the email + API token (or the site address is wrong)"; exit 1; }
          echo "✓ Jira login works ($(jq -r '.displayName' <<<"$me"))"
          P=$(cfg '.jira.project')
          proj=$(_jira GET "3/project/$P") || { echo "✗ Project $P not found or no access"; exit 1; }
          echo "✓ Project $P: $(jq -r '.name' <<<"$proj")"
          names=$(_jira GET "3/project/$P/statuses" | jq -r '[.[].statuses[].name] | unique | .[]' || true)
          for k in refining needs_info ready in_progress in_review; do
            n=$(cfg ".jira.statuses.$k")
            [ -z "$n" ] && continue
            grep -qixF "$n" <<<"$names" && echo "✓ status '$n'" || echo "! status '$n' not in $P (that step will be skipped; add it to the workflow or change the config)"
          done

      - name: Slack
        id: slack
        env:
          SLACK_BOT_TOKEN: ${{ secrets.SLACK_BOT_TOKEN }}
          SLACK_USER_ID: ${{ secrets.SLACK_USER_ID }}
        run: |
          [ -n "$SLACK_BOT_TOKEN" ] && echo "✓ SLACK_BOT_TOKEN is set" || { echo "! SLACK_BOT_TOKEN is missing: Slack messages are off"; exit 0; }
          [[ "$SLACK_USER_ID" =~ ^[UW][A-Z0-9]+$ ]] && echo "✓ SLACK_USER_ID looks right" || echo "✗ SLACK_USER_ID should be a member ID like U012ABCDEF"
          echo "send=true" >> "$GITHUB_OUTPUT"
      - name: "Slack: test message"
        if: steps.slack.outputs.send == 'true'
        uses: ./.github/actions/slack
        with:
          token: ${{ secrets.SLACK_BOT_TOKEN }}
          user: ${{ secrets.SLACK_USER_ID }}
          text: ":white_check_mark: ticket-to-ship self-test: Slack works for ${{ github.repository }}"

      - name: GitHub settings
        env:
          GH_TOKEN: ${{ github.token }}
        run: |
          p=$(gh api "repos/$GITHUB_REPOSITORY/actions/permissions/workflow" 2>/dev/null || echo '{}')
          if [ "$(jq -r '.can_approve_pull_request_reviews // empty' <<<"$p")" = "true" ]; then echo "✓ Actions may open pull requests"
          elif [ -z "$(jq -r '.can_approve_pull_request_reviews // empty' <<<"$p")" ]; then echo "! Could not read the Actions setting; check Settings → Actions → General → 'Allow GitHub Actions to create and approve pull requests'"
          else echo "✗ Turn on Settings → Actions → General → 'Allow GitHub Actions to create and approve pull requests'"; exit 1; fi
          echo "✓ Default branch: $(gh repo view "$GITHUB_REPOSITORY" --json defaultBranchRef -q .defaultBranchRef.name)"
````
