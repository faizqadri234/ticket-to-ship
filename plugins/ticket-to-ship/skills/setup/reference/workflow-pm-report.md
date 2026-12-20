# `.github/workflows/pm-report.yml`

Weekly PM report to Slack (schedule and manual). Write it unchanged; ask the user whether they want the schedule.

No placeholders.

Write everything inside the fence below to `.github/workflows/pm-report.yml`, exactly.

````yaml
name: PM report

# Weekly status report to Slack. The workflow gathers the facts in code; the PM agent only
# writes the summary (read-only). It never moves tickets or assigns work.
on:
  schedule:
    - cron: "0 6 * * 1"          # Mondays 06:00 UTC; change or delete this line to turn it off
  workflow_dispatch:
    inputs:
      days: { description: "How many days to cover", default: "7" }

permissions:
  contents: read
  pull-requests: read

jobs:
  report:
    runs-on: ubuntu-latest
    timeout-minutes: 20
    steps:
      - uses: actions/checkout@v6
        with:
          persist-credentials: false

      - name: Gather the facts
        env:
          JIRA_BASE_URL: ${{ secrets.JIRA_BASE_URL }}
          JIRA_EMAIL: ${{ secrets.JIRA_EMAIL }}
          JIRA_API_TOKEN: ${{ secrets.JIRA_API_TOKEN }}
          GH_TOKEN: ${{ github.token }}
          DAYS: ${{ inputs.days || '7' }}
        run: |
          set -euo pipefail
          source .github/scripts/t2s.sh
          source .github/scripts/jira.sh
          [[ "$DAYS" =~ ^[0-9]{1,3}$ ]] || DAYS=7
          PROJECT=$(cfg '.jira.project'); LABEL=$(cfg '.jira.label' claude-fix)
          mkdir -p .t2s; echo ".t2s/" >> .git/info/exclude
          jira_search "project = $PROJECT AND updated >= -${DAYS}d ORDER BY updated DESC" \
            "summary,status,labels,created,updated,statuscategorychangedate,resolutiondate" 100 \
            | jq '[.issues[] | {key, title: .fields.summary, status: .fields.status.name,
                   category: .fields.status.statusCategory.key, labels: .fields.labels,
                   created: .fields.created, updated: .fields.updated,
                   status_since: .fields.statuscategorychangedate, resolved: .fields.resolutiondate}]' > .t2s/issues.json
          since=$(date -u -d "-${DAYS} days" +%Y-%m-%d)
          gh pr list --state all --limit 100 --search "updated:>=$since" \
            --json number,title,state,isDraft,createdAt,mergedAt,updatedAt,headRefName,reviewDecision,url > .t2s/prs.json
          now=$(date -u +%s)
          {
            echo "Period: last $DAYS days (to $(date -u +%Y-%m-%d))"
            echo "Tickets updated: $(jq length .t2s/issues.json) · done: $(jq '[.[] | select(.category=="done")] | length' .t2s/issues.json)"
            echo "Tickets with '$LABEL': $(jq --arg l "$LABEL" '[.[] | select(.labels | index($l))] | length' .t2s/issues.json)"
            echo "Waiting for an answer (needs-info): $(jq -r '[.[] | select(.labels | index("needs-info")) | .key] | join(", ")' .t2s/issues.json)"
            echo "PRs merged: $(jq '[.[] | select(.mergedAt != null)] | length' .t2s/prs.json) · open: $(jq '[.[] | select(.state=="OPEN")] | length' .t2s/prs.json)"
            echo
            echo "Stuck (not done, same status category for more than 3 days):"
            jq -r --argjson now "$now" '.[] | select(.category != "done" and .status_since != null)
              | ((.status_since[0:19] + "Z") | fromdateiso8601) as $t
              | select(($now - $t) > 259200) | "- \(.key) \(.title) — \(.status) for \((($now - $t) / 86400) | floor) days"' .t2s/issues.json || true
            echo
            echo "Open PRs older than 2 days:"
            jq -r --argjson now "$now" '.[] | select(.state=="OPEN") | (.createdAt | fromdateiso8601) as $t
              | select(($now - $t) > 172800) | "- #\(.number) \(.title) (\((($now - $t) / 86400) | floor) days, draft: \(.isDraft))"' .t2s/prs.json || true
          } > .t2s/facts.md
          cat .t2s/facts.md

      - name: Install Claude Code
        run: npm install -g @anthropic-ai/claude-code

      - name: PM agent
        env:
          CLAUDE_CODE_OAUTH_TOKEN: ${{ secrets.CLAUDE_CODE_OAUTH_TOKEN }}
        run: |
          set -o pipefail
          source .github/scripts/t2s.sh
          MODEL=$(cfg_model '.models.pm' haiku)
          claude_token
          claude -p "$(cat .github/claude/pm.md)" --model "$MODEL" \
            --allowedTools "Read,Glob,Grep" \
            --disallowedTools "Edit,Write,Bash,WebFetch,WebSearch,NotebookEdit" \
            --max-turns 20 --output-format json > "$RUNNER_TEMP/pm.json" || true
          claude_result "$RUNNER_TEMP/pm.json" .t2s/report.md || { echo "::error::The PM agent did not finish"; exit 1; }
          cat .t2s/report.md
          { echo "## Weekly report"; cat .t2s/report.md; } >> "$GITHUB_STEP_SUMMARY"
          set_out text "$(head -c 3500 .t2s/report.md)"
        id: pm

      - name: "Slack: report"
        uses: ./.github/actions/slack
        with:
          token: ${{ secrets.SLACK_BOT_TOKEN }}
          user: ${{ secrets.SLACK_USER_ID }}
          text: ":bar_chart: *Weekly report*\n${{ steps.pm.outputs.text }}"
````
