# `.github/workflows/claude-fix.yml`

The fix workflow. Write it to `.github/workflows/claude-fix.yml` in the user's repository, replacing every placeholder. Keep the security properties described in SKILL.md.

| Placeholder | Replace with |
|---|---|
| `__JIRA_PROJECT__` | the Jira project key, e.g. `APP` |
| `__LABEL__` | the trigger label, e.g. `claude-fix` |
| `__DEFAULT_BRANCH__` | the default branch, e.g. `main` |
| `__CHECK_CMD__` | the check command, e.g. `tools/ci_check.sh` |
| `__PROTECTED_RE__` | an extended regex of paths Claude must not change, e.g. `^(\.github/|tools/ci_check\.sh|signing/)` |
| `# __TOOLCHAIN_SETUP__` | the steps that install the project's toolchain, with caching |

```yaml
name: Claude fixes a Jira ticket

# Started by the Jira Automation rule "Send to Claude" (a __JIRA_PROJECT__ ticket created with the
# label __LABEL__). Claude Code edits the code on this runner, the check command must pass, then the
# workflow opens a pull request and (optionally) builds a test artifact with build.yml.
# Nothing is merged automatically: a person reviews and merges the PR.
on:
  repository_dispatch:
    types: [jira-ticket]

permissions:
  contents: write
  pull-requests: write

concurrency:
  group: claude-fix-${{ github.event.client_payload.key }}
  cancel-in-progress: false

jobs:
  fix:
    runs-on: ubuntu-latest
    timeout-minutes: 60
    outputs:
      key: ${{ steps.ticket.outputs.key }}
      title: ${{ steps.ticket.outputs.title }}
      branch: ${{ steps.pr.outputs.branch }}
      pr_url: ${{ steps.pr.outputs.pr_url }}
    env:
      KEY: ${{ github.event.client_payload.key }}
      JIRA_BASE_URL: ${{ secrets.JIRA_BASE_URL }}
      JIRA_EMAIL: ${{ secrets.JIRA_EMAIL }}
      JIRA_API_TOKEN: ${{ secrets.JIRA_API_TOKEN }}
      RUN_URL: ${{ github.server_url }}/${{ github.repository }}/actions/runs/${{ github.run_id }}
    steps:
      - uses: actions/checkout@v4
        with:
          persist-credentials: false   # Claude's step never sees a GitHub token

      - name: Read the Jira ticket
        id: ticket
        run: |
          set -euo pipefail
          [[ "$KEY" =~ ^__JIRA_PROJECT__-[0-9]+$ ]] || { echo "::error::Unexpected ticket key '$KEY'"; exit 1; }
          source .github/scripts/jira.sh
          jira_get "$KEY" "summary,description,labels,project" > "$RUNNER_TEMP/issue.json"
          # Re-check in Jira itself: the dispatch payload alone is not trusted.
          jq -e '.fields.project.key == "__JIRA_PROJECT__" and (.fields.labels | index("__LABEL__"))' "$RUNNER_TEMP/issue.json" >/dev/null \
            || { echo "::error::$KEY is not a __JIRA_PROJECT__ ticket with the __LABEL__ label"; exit 1; }
          title=$(jq -r '.fields.summary' "$RUNNER_TEMP/issue.json" | tr -d '\r\n' | cut -c1-120)
          mkdir -p .ticket
          { echo "# $KEY: $title"; echo; jq -r '.fields.description // "(no description)"' "$RUNNER_TEMP/issue.json"; } > .ticket/ticket.md
          echo "key=$KEY" >> "$GITHUB_OUTPUT"
          d="EOF_$(openssl rand -hex 8)"
          { echo "title<<$d"; echo "$title"; echo "$d"; } >> "$GITHUB_OUTPUT"
          echo "TITLE<<$d" >> "$GITHUB_ENV"; echo "$title" >> "$GITHUB_ENV"; echo "$d" >> "$GITHUB_ENV"
          cat .ticket/ticket.md

      - name: Mark the ticket as started
        run: |
          source .github/scripts/jira.sh
          jira_move "$KEY" "In Progress"
          jira_comment "$KEY" "Claude is working on this. [Follow the run|${RUN_URL}]"

      - name: "Slack: started"
        uses: slackapi/slack-github-action@v4.1.0
        continue-on-error: true
        with:
          method: chat.postMessage
          token: ${{ secrets.SLACK_BOT_TOKEN }}
          payload: |
            {"channel": ${{ toJSON(secrets.SLACK_USER_ID) }}, "text": ${{ toJSON(format(':robot_face: Claude started *{0}*: {1} · {2}', env.KEY, steps.ticket.outputs.title, env.RUN_URL)) }}}

      # __TOOLCHAIN_SETUP__

      - name: Install Claude Code
        run: npm install -g @anthropic-ai/claude-code

      - name: Claude fixes the ticket
        env:
          # Only Claude's own token: no Jira, Slack or GitHub secrets in this step.
          CLAUDE_CODE_OAUTH_TOKEN: ${{ secrets.CLAUDE_CODE_OAUTH_TOKEN }}
          JIRA_API_TOKEN: ""
          JIRA_EMAIL: ""
        run: |
          set -o pipefail
          # Tokens copied from a terminal can pick up line breaks or spaces; strip them.
          CLAUDE_CODE_OAUTH_TOKEN="$(printf '%s' "$CLAUDE_CODE_OAUTH_TOKEN" | tr -d '[:space:]')"
          export CLAUDE_CODE_OAUTH_TOKEN
          # The only tools: read/search/edit files in this checkout, and run the one check command
          # exactly (no arguments, no other program). No web access, no permission-mode change.
          claude -p "$(cat .github/claude/fix-prompt.md)" \
            --allowedTools "Read,Edit,Write,Glob,Grep,Bash(__CHECK_CMD__),Bash(./__CHECK_CMD__)" \
            --disallowedTools "WebFetch,WebSearch" \
            --max-turns 80 \
            --output-format json > "$RUNNER_TEMP/claude.json" || true
          jq -r '.result // "Claude did not return a summary."' "$RUNNER_TEMP/claude.json" > "$RUNNER_TEMP/summary.md" \
            || echo "Claude did not return a summary." > "$RUNNER_TEMP/summary.md"
          echo "---- Claude's summary ----"; cat "$RUNNER_TEMP/summary.md"
          jq '{is_error, num_turns, duration_ms, total_cost_usd}' "$RUNNER_TEMP/claude.json" || true
          # Explicit check: jq's `//` treats false as missing, so `.is_error // true` would be wrong.
          if [ "$(jq -r 'if .is_error == false then "ok" else "error" end' "$RUNNER_TEMP/claude.json" 2>/dev/null)" != "ok" ]; then
            echo "::error::Claude Code did not finish: $(head -c 300 "$RUNNER_TEMP/summary.md")"; exit 1
          fi

      - name: Check what Claude changed
        id: changes
        run: |
          set -euo pipefail
          rm -rf .ticket
          git status --porcelain
          if git status --porcelain | awk '{print $2}' | grep -qE '__PROTECTED_RE__'; then
            echo "::error::Claude changed protected files"; exit 1
          fi
          if [ -z "$(git status --porcelain)" ]; then echo "changed=false" >> "$GITHUB_OUTPUT"; else echo "changed=true" >> "$GITHUB_OUTPUT"; fi

      - name: Check the change
        if: steps.changes.outputs.changed == 'true'
        run: __CHECK_CMD__

      - name: No changes
        if: steps.changes.outputs.changed == 'false'
        run: |
          source .github/scripts/jira.sh
          jira_comment "$KEY" "Claude made no changes. Its notes:"$'\n\n'"$(cat "$RUNNER_TEMP/summary.md")"

      - name: "Slack: no changes"
        if: steps.changes.outputs.changed == 'false'
        uses: slackapi/slack-github-action@v4.1.0
        continue-on-error: true
        with:
          method: chat.postMessage
          token: ${{ secrets.SLACK_BOT_TOKEN }}
          payload: |
            {"channel": ${{ toJSON(secrets.SLACK_USER_ID) }}, "text": ${{ toJSON(format(':speech_balloon: Claude made no changes for *{0}*. Its notes are on the ticket. {1}', env.KEY, env.RUN_URL)) }}}

      - name: Commit, push and open a pull request
        id: pr
        if: steps.changes.outputs.changed == 'true'
        env:
          GH_TOKEN: ${{ github.token }}
          REPO: ${{ github.repository }}
        run: |
          set -euo pipefail
          branch="claude/$KEY"
          git config user.name "github-actions[bot]"
          git config user.email "41898282+github-actions[bot]@users.noreply.github.com"
          git checkout -b "$branch"
          git add -A
          git commit -q -F - <<EOF
          $KEY: $TITLE

          Automated fix by Claude Code from Jira ticket $KEY.

          Co-Authored-By: Claude <noreply@anthropic.com>
          EOF
          gh auth setup-git          # git uses the gh credential helper for this push only
          git push -f origin "HEAD:refs/heads/$branch"
          echo "branch=$branch" >> "$GITHUB_OUTPUT"
          { cat "$RUNNER_TEMP/summary.md"; echo; echo "---"; echo "Jira: ${JIRA_BASE_URL%/}/browse/$KEY · [Claude's run]($RUN_URL)"; } > "$RUNNER_TEMP/pr.md"
          url=$(gh pr list --head "$branch" --state open --json url -q '.[0].url' || true)
          if [ -z "$url" ]; then
            url=$(gh pr create --base __DEFAULT_BRANCH__ --head "$branch" --title "$KEY: $TITLE" --body-file "$RUNNER_TEMP/pr.md") || {
              echo "::warning::Could not open a PR (enable 'Allow GitHub Actions to create and approve pull requests' in Settings > Actions > General). Linking the branch instead."
              url="${{ github.server_url }}/${REPO}/compare/__DEFAULT_BRANCH__...${branch}?expand=1"
            }
          fi
          echo "pr_url=$url" >> "$GITHUB_OUTPUT"
          source .github/scripts/jira.sh
          jira_comment "$KEY" "Claude's fix is ready for review: ${url}"$'\n\n'"$(cat "$RUNNER_TEMP/summary.md")"
          jira_move "$KEY" "In Review"

      - name: Report failure to Jira
        if: failure()
        run: |
          source .github/scripts/jira.sh
          jira_comment "$KEY" "Claude could not finish this ticket. [See the run|${RUN_URL}]"

      - name: "Slack: failed"
        if: failure()
        uses: slackapi/slack-github-action@v4.1.0
        continue-on-error: true
        with:
          method: chat.postMessage
          token: ${{ secrets.SLACK_BOT_TOKEN }}
          payload: |
            {"channel": ${{ toJSON(secrets.SLACK_USER_ID) }}, "text": ${{ toJSON(format(':x: Claude could not finish *{0}* · {1}', env.KEY, env.RUN_URL)) }}}

  # Optional: build a test artifact from Claude's branch and DM the link (build.yml).
  # Without a build, delete this job; the PR link is then in Jira, and you can add a
  # "Slack: PR ready" step after the PR step, like the ones above.
  build:
    needs: fix
    if: needs.fix.outputs.branch != ''
    permissions:
      contents: read
    uses: ./.github/workflows/build.yml
    with:
      ref: ${{ needs.fix.outputs.branch }}
      jira_key: ${{ needs.fix.outputs.key }}
      title: ${{ needs.fix.outputs.title }}
      pr_url: ${{ needs.fix.outputs.pr_url }}
    secrets: inherit
```
