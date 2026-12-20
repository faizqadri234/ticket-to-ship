# `.github/workflows/board.yml`

Keeps the pinned "ticket-to-ship board" issue up to date. Write it unchanged; uncomment the schedule only if the user wants a regular refresh.

No placeholders.

Write everything inside the fence below to `.github/workflows/board.yml`, exactly.

````yaml
name: ticket-to-ship board

# Keeps one pinned issue, "ticket-to-ship board", up to date: what needs a person, which agent
# and model is running, what's waiting, failed or done. No AI. Runs when a ticket run starts or
# finishes, and by hand. Add a schedule below if you also want a regular refresh (it costs
# Actions minutes on private repositories).
on:
  workflow_run:
    workflows: [ticket-to-ship]
    types: [requested, in_progress, completed]
  workflow_dispatch:
  # schedule:
  #   - cron: "*/30 * * * *"

permissions:
  contents: read
  actions: read
  pull-requests: read
  issues: write

concurrency:
  group: t2s-board
  cancel-in-progress: true

jobs:
  board:
    runs-on: ubuntu-latest
    timeout-minutes: 10
    steps:
      - uses: actions/checkout@v6
        with:
          persist-credentials: false

      - name: Gather
        env:
          GH_TOKEN: ${{ github.token }}
          JIRA_BASE_URL: ${{ secrets.JIRA_BASE_URL }}
          JIRA_EMAIL: ${{ secrets.JIRA_EMAIL }}
          JIRA_API_TOKEN: ${{ secrets.JIRA_API_TOKEN }}
        run: |
          set -uo pipefail
          source .github/scripts/t2s.sh
          source .github/scripts/jira.sh
          mkdir -p .t2s
          P=$(cfg '.jira.project'); L=$(cfg '.jira.label' claude-fix)
          jira_search "project = $P AND labels = \"$L\" AND (statusCategory != Done OR updated >= -7d) ORDER BY updated DESC" \
            "summary,status,labels,updated" 100 > .t2s/issues.json || { echo "::warning::Could not read Jira"; echo '{"issues":[]}' > .t2s/issues.json; }
          gh api "repos/$GITHUB_REPOSITORY/actions/workflows/ticket.yml/runs?per_page=60" -q '.workflow_runs' > .t2s/runs.json || echo '[]' > .t2s/runs.json
          echo '{}' > .t2s/jobs.json
          for id in $(jq -r '.[] | select(.status != "completed") | .id' .t2s/runs.json); do
            gh api "repos/$GITHUB_REPOSITORY/actions/runs/$id/jobs?per_page=50" -q '[.jobs[] | {name, status}]' > .t2s/j.json || echo '[]' > .t2s/j.json
            jq --arg id "$id" --slurpfile j .t2s/j.json '. + {($id): $j[0]}' .t2s/jobs.json > .t2s/jobs2.json && mv .t2s/jobs2.json .t2s/jobs.json
          done
          gh pr list --state all --limit 60 --search "head:claude/" \
            --json number,title,state,isDraft,headRefName,url,mergedAt,updatedAt > .t2s/prs.json || echo '[]' > .t2s/prs.json
          python3 .github/scripts/board.py build --issues .t2s/issues.json --runs .t2s/runs.json --jobs .t2s/jobs.json \
            --prs .t2s/prs.json --label "$L" --refining "$(cfg '.jira.statuses.refining' Refining)" \
            --repo-url "$GITHUB_SERVER_URL/$GITHUB_REPOSITORY" --jira-url "${JIRA_BASE_URL%/}" > .t2s/board.json
          python3 .github/scripts/board.py md .t2s/board.json > .t2s/body.md
          jq '.counts' .t2s/board.json
          cat .t2s/body.md >> "$GITHUB_STEP_SUMMARY"

      - name: Update the board issue
        env:
          GH_TOKEN: ${{ github.token }}
        run: |
          set -euo pipefail
          title="ticket-to-ship board"
          n=$(gh issue list --label ticket-to-ship-board --state open --limit 1 --json number -q '.[0].number' || true)
          if [ -z "$n" ]; then
            gh label create ticket-to-ship-board --color 0E8A16 --description "Pipeline dashboard" 2>/dev/null || true
            url=$(gh issue create --title "$title" --label ticket-to-ship-board --body-file .t2s/body.md)
            n=${url##*/}
          else
            gh issue edit "$n" --body-file .t2s/body.md >/dev/null
          fi
          # Pin it (checked every run, in case an earlier run was cancelled before pinning).
          if [ "$(gh issue view "$n" --json isPinned -q .isPinned)" != "true" ]; then
            id=$(gh issue view "$n" --json id -q .id)
            gh api graphql -f query='mutation($id:ID!){pinIssue(input:{issueId:$id}){issue{number}}}' -f id="$id" >/dev/null \
              || echo "::notice::Could not pin the board issue; pin it by hand if you like"
          fi
          echo "Board: $GITHUB_SERVER_URL/$GITHUB_REPOSITORY/issues/$n"
````
