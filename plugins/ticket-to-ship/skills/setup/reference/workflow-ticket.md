# `.github/workflows/ticket.yml`

The entry workflow. Jira sends `repository_dispatch` with a key and a stage; it runs the BA stage (refine) or the Dev → QA → PR → Review + Build stage (build). Write it unchanged.

No placeholders.

Write everything inside the fence below to `.github/workflows/ticket.yml`, exactly.

````yaml
name: ticket-to-ship
run-name: "${{ github.event.client_payload.key || inputs.key }} · ${{ github.event.client_payload.stage || inputs.stage || 'refine' }}"

# Entry point. A Jira Automation rule sends a repository_dispatch:
#   {"event_type": "jira-ticket", "client_payload": {"key": "APP-12", "stage": "refine" | "build"}}
# refine: BA agent → spec (or a question).   build: Dev → QA (→ one rework) → PR → Review + Build.
# AI jobs (agent-*.yml) get read-only repository access and only the Claude token. The small
# jobs here that talk to Jira, Slack and GitHub run no AI.
on:
  repository_dispatch:
    types: [jira-ticket]
  workflow_dispatch:
    inputs:
      key: { description: "Jira key, e.g. APP-12", required: true }
      stage: { description: "refine or build", required: true, default: "refine" }

permissions:
  contents: read

concurrency:
  group: t2s-${{ github.event.client_payload.key || inputs.key }}
  cancel-in-progress: false

env:
  KEY: ${{ github.event.client_payload.key || inputs.key }}
  STAGE: ${{ github.event.client_payload.stage || inputs.stage || 'refine' }}
  REASON: ${{ github.event.client_payload.reason || '' }}
  RUN_URL: ${{ github.server_url }}/${{ github.repository }}/actions/runs/${{ github.run_id }}

jobs:
  # ── Read the ticket, check it may be worked on, decide what runs ─────────────────────────
  read:
    name: "Read ticket"
    runs-on: ubuntu-latest
    timeout-minutes: 10
    outputs:
      go: ${{ steps.t.outputs.go }}
      run_ba: ${{ steps.t.outputs.run_ba }}
      run_build: ${{ steps.t.outputs.run_build }}
      mode: ${{ steps.t.outputs.mode }}
      title: ${{ steps.t.outputs.title }}
      labels: ${{ steps.t.outputs.labels }}
      may_ask: ${{ steps.t.outputs.may_ask }}
      asked: ${{ steps.t.outputs.asked }}
      size: ${{ steps.t.outputs.size }}
      dev_model: ${{ steps.t.outputs.dev_model }}
      qa_depth: ${{ steps.t.outputs.qa_depth }}
      ba_model: ${{ steps.t.outputs.ba_model }}
      qa_model: ${{ steps.t.outputs.qa_model }}
      review_model: ${{ steps.t.outputs.review_model }}
      escalate_model: ${{ steps.t.outputs.escalate_model }}
      max_rework: ${{ steps.t.outputs.max_rework }}
      build_enabled: ${{ steps.t.outputs.build_enabled }}
    steps:
      - uses: actions/checkout@v6
        with:
          persist-credentials: false

      - name: Read and check the ticket
        id: t
        env:
          JIRA_BASE_URL: ${{ secrets.JIRA_BASE_URL }}
          JIRA_EMAIL: ${{ secrets.JIRA_EMAIL }}
          JIRA_API_TOKEN: ${{ secrets.JIRA_API_TOKEN }}
        run: |
          set -euo pipefail
          source .github/scripts/t2s.sh
          source .github/scripts/jira.sh
          PROJECT=$(cfg '.jira.project'); LABEL=$(cfg '.jira.label' claude-fix)
          MODE=$(cfg '.flow.mode' adlc); [[ "$MODE" =~ ^(adlc|dev-only)$ ]] || MODE=adlc
          echo "mode=$MODE" >> "$GITHUB_OUTPUT"
          no() { echo "::notice::$1"; echo "go=false" >> "$GITHUB_OUTPUT"; exit 0; }

          [[ "$KEY" =~ ^${PROJECT}-[0-9]+$ ]] || { echo "::error::'$KEY' is not a $PROJECT ticket key"; exit 1; }
          [[ "$STAGE" =~ ^(refine|build)$ ]] || { echo "::error::Unknown stage '$STAGE'"; exit 1; }

          issue=$(jira_get "$KEY" "summary,description,labels,status,project,comment")
          [ "$(jq -r '.fields.project.key' <<<"$issue")" = "$PROJECT" ] || no "$KEY is not in project $PROJECT"
          jq -e --arg l "$LABEL" '.fields.labels | index($l)' <<<"$issue" >/dev/null || no "$KEY has no '$LABEL' label"

          # Loop guard: a reply-triggered run whose newest comment is the pipeline's own does nothing.
          if [ "$REASON" = "reply" ]; then
            last=$(jq -r '.fields.comment.comments | last | .body // ""' <<<"$issue")
            [[ "$last" == "$T2S_MARK"* ]] && no "Newest comment on $KEY is the pipeline's own"
            jq -e '.fields.labels | index("needs-info")' <<<"$issue" >/dev/null || no "$KEY is not waiting for an answer"
          fi

          title=$(jq -r '.fields.summary // ""' <<<"$issue" | tr -d '\r' | head -c 200)
          labels=$(jq -r '.fields.labels | join(",")' <<<"$issue")
          set_out title "$title"
          echo "labels=$labels" >> "$GITHUB_OUTPUT"

          mkdir -p .t2s/out
          {
            echo "# $KEY: $title"
            echo
            echo "Status: $(jq -r '.fields.status.name' <<<"$issue") · Labels: $labels"
            echo
            echo "## Description"
            jq -r '.fields.description // "(no description)"' <<<"$issue"
            echo
            echo "## Comments (oldest first)"
            jq -r '.fields.comment.comments[]? | "\n--- \(.author.displayName // "someone"), \(.created[0:16]) ---\n\(.body)"' <<<"$issue"
          } > .t2s/out/ticket.md

          asked=$(jq --arg m "$T2S_MARK ❓" '[.fields.comment.comments[]? | select(.body | startswith($m))] | length' <<<"$issue")
          maxq=$(cfg '.flow.max_questions' 2); [[ "$maxq" =~ ^[0-9]+$ ]] || maxq=2
          echo "asked=$asked" >> "$GITHUB_OUTPUT"
          if [ "$asked" -lt "$maxq" ]; then echo "may_ask=true" >> "$GITHUB_OUTPUT"; else echo "may_ask=false" >> "$GITHUB_OUTPUT"; fi

          run_ba=false; run_build=false
          if [ "$STAGE" = "refine" ] && [ "$MODE" = "adlc" ]; then run_ba=true; else run_build=true; fi

          size=M; risk=low   # no spec: plain size-M routing
          if [ "$run_build" = "true" ]; then
            # The latest spec comment (people may have edited it in Jira; that version wins).
            jq -r '[.fields.comment.comments[]? | select(.body | contains("[ticket-to-ship:spec]"))] | last | .body // ""' <<<"$issue" \
              | sed "1s/^\[ticket-to-ship\] //" | jira_to_md > .t2s/out/spec.md
            if [ -s .t2s/out/spec.md ]; then
              size=$(line_value SIZE .t2s/out/spec.md | tr -cd 'SML' | cut -c1); [[ "$size" =~ ^[SML]$ ]] || size=M
              risk=$(line_value RISK .t2s/out/spec.md | awk '{print tolower($1)}'); [[ "$risk" =~ ^(low|high)$ ]] || risk=high
            else
              rm -f .t2s/out/spec.md
            fi
          fi

          {
            echo "go=true"; echo "run_ba=$run_ba"; echo "run_build=$run_build"; echo "size=$size"
            echo "dev_model=$(route_model "$size" "$risk" "$labels")"
            echo "qa_depth=$(qa_depth "$size")"
            echo "ba_model=$(cfg_model '.models.ba' haiku)"
            echo "qa_model=$(cfg_model '.models.qa' sonnet)"
            echo "review_model=$(cfg_model '.models.review' sonnet)"
            echo "escalate_model=$(cfg_model '.models.escalate' opus)"
            mr=$(cfg '.flow.max_rework' 1); [[ "$mr" =~ ^[01]$ ]] || mr=1; echo "max_rework=$mr"
            be=$(cfg '.build.enabled' true); [ "$be" = "false" ] || be=true; echo "build_enabled=$be"
          } >> "$GITHUB_OUTPUT"

      - uses: actions/upload-artifact@v6
        if: steps.t.outputs.go == 'true'
        with:
          name: t2s-ticket
          path: .t2s/out/
          retention-days: 7

      - name: "Jira: status and comment"
        if: steps.t.outputs.go == 'true'
        env:
          JIRA_BASE_URL: ${{ secrets.JIRA_BASE_URL }}
          JIRA_EMAIL: ${{ secrets.JIRA_EMAIL }}
          JIRA_API_TOKEN: ${{ secrets.JIRA_API_TOKEN }}
          RUN_BA: ${{ steps.t.outputs.run_ba }}
          DEV_MODEL: ${{ steps.t.outputs.dev_model }}
        run: |
          source .github/scripts/t2s.sh
          source .github/scripts/jira.sh
          if [ "$RUN_BA" = "true" ]; then
            jira_move "$KEY" "$(cfg '.jira.statuses.refining')"
            jira_comment "$KEY" "🔎 The BA agent is reading this ticket. [Run|$RUN_URL]"
          else
            jira_move "$KEY" "$(cfg '.jira.statuses.in_progress')"
            jira_comment "$KEY" "🛠️ Building with the Dev agent ($DEV_MODEL). [Run|$RUN_URL]"
          fi

      - name: "Slack: started"
        if: steps.t.outputs.go == 'true' && steps.t.outputs.run_build == 'true'
        uses: ./.github/actions/slack
        with:
          token: ${{ secrets.SLACK_BOT_TOKEN }}
          user: ${{ secrets.SLACK_USER_ID }}
          text: ":hammer_and_wrench: Building *${{ env.KEY }}*: ${{ steps.t.outputs.title }} (Dev: ${{ steps.t.outputs.dev_model }}) · ${{ env.RUN_URL }}"

  # ── refine stage ─────────────────────────────────────────────────────────────────────────
  ba:
    name: "BA (${{ needs.read.outputs.ba_model }})"
    needs: read
    if: needs.read.outputs.go == 'true' && needs.read.outputs.run_ba == 'true'
    uses: ./.github/workflows/agent-ba.yml
    with:
      key: ${{ github.event.client_payload.key || inputs.key }}
      model: ${{ needs.read.outputs.ba_model }}
      may_ask: ${{ needs.read.outputs.may_ask }}
      asked: ${{ needs.read.outputs.asked }}
    secrets:
      CLAUDE_CODE_OAUTH_TOKEN: ${{ secrets.CLAUDE_CODE_OAUTH_TOKEN }}

  after_ba:
    name: "Post spec or question"
    needs: [read, ba]
    runs-on: ubuntu-latest
    timeout-minutes: 10
    outputs:
      build: ${{ steps.s.outputs.build }}
      dev_model: ${{ steps.s.outputs.dev_model }}
      qa_depth: ${{ steps.s.outputs.qa_depth }}
    env:
      JIRA_BASE_URL: ${{ secrets.JIRA_BASE_URL }}
      JIRA_EMAIL: ${{ secrets.JIRA_EMAIL }}
      JIRA_API_TOKEN: ${{ secrets.JIRA_API_TOKEN }}
      DECISION: ${{ needs.ba.outputs.decision }}
      SIZE: ${{ needs.ba.outputs.size }}
      RISK: ${{ needs.ba.outputs.risk }}
      LABELS: ${{ needs.read.outputs.labels }}
    steps:
      - uses: actions/checkout@v6
        with:
          persist-credentials: false
      - uses: actions/download-artifact@v7
        with:
          name: t2s-ba
          path: .t2s/in

      - name: Post the question or the spec
        id: s
        run: |
          set -euo pipefail
          source .github/scripts/t2s.sh
          source .github/scripts/jira.sh
          if [ "$DECISION" = "question" ]; then
            # Comment first, then label, so the "answer" rule doesn't fire on our own comment.
            jira_comment "$KEY" "❓ *Question from the BA agent:* $(cat .t2s/in/ba-question.md)
          Reply in a comment and the BA agent will continue."
            jira_label "$KEY" add needs-info
            jira_move "$KEY" "$(cfg '.jira.statuses.needs_info')"
            set_out question "$(cat .t2s/in/ba-question.md)"
            echo "build=false" >> "$GITHUB_OUTPUT"
            exit 0
          fi
          jira_label "$KEY" remove needs-info
          for s in s m l; do jira_label "$KEY" remove "size-$s"; done
          jira_label "$KEY" add "size-$(tr 'SML' 'sml' <<<"$SIZE")"
          [ "$RISK" = "high" ] && jira_label "$KEY" add risk-high || jira_label "$KEY" remove risk-high
          jira_comment "$KEY" "$(md_to_jira < .t2s/in/ba-spec.md)"
          echo "dev_model=$(route_model "$SIZE" "$RISK" "$LABELS")" >> "$GITHUB_OUTPUT"
          echo "qa_depth=$(qa_depth "$SIZE")" >> "$GITHUB_OUTPUT"
          if auto_approved "$SIZE"; then
            jira_move "$KEY" "$(cfg '.jira.statuses.in_progress')"
            echo "build=true" >> "$GITHUB_OUTPUT"
          else
            jira_comment "$KEY" "🔎 Spec ready (size $SIZE). Edit the spec comment if needed, then move this ticket to *$(cfg '.jira.statuses.ready' 'Ready for Dev')* to build it."
            echo "build=false" >> "$GITHUB_OUTPUT"
          fi

      - name: "Slack: BA result"
        uses: ./.github/actions/slack
        with:
          token: ${{ secrets.SLACK_BOT_TOKEN }}
          user: ${{ secrets.SLACK_USER_ID }}
          text: >-
            ${{ needs.ba.outputs.decision == 'question'
                && format(':question: *{0}* needs an answer: {1} · reply on the ticket', env.KEY, steps.s.outputs.question)
                || (steps.s.outputs.build == 'true'
                    && format(':mag: Spec ready for *{0}* (size {1}), building now with {2} · {3}', env.KEY, env.SIZE, steps.s.outputs.dev_model, env.RUN_URL)
                    || format(':mag: Spec ready for *{0}* (size {1}): review it, then move the ticket to Ready for Dev', env.KEY, env.SIZE)) }}

  # ── build stage ──────────────────────────────────────────────────────────────────────────
  dev:
    name: "Dev (${{ needs.read.outputs.run_build == 'true' && needs.read.outputs.dev_model || needs.after_ba.outputs.dev_model }})"
    needs: [read, after_ba]
    if: >-
      !cancelled() && needs.read.outputs.go == 'true' &&
      (needs.read.outputs.run_build == 'true' || needs.after_ba.outputs.build == 'true')
    uses: ./.github/workflows/agent-dev.yml
    with:
      key: ${{ github.event.client_payload.key || inputs.key }}
      model: ${{ needs.read.outputs.run_build == 'true' && needs.read.outputs.dev_model || needs.after_ba.outputs.dev_model }}
      mode: first
      out: dev
    secrets:
      CLAUDE_CODE_OAUTH_TOKEN: ${{ secrets.CLAUDE_CODE_OAUTH_TOKEN }}

  dev_escalate:
    name: "Dev retry (${{ needs.read.outputs.escalate_model }})"
    needs: [read, dev]
    if: >-
      !cancelled() && needs.dev.result == 'success' &&
      needs.dev.outputs.changed == 'true' && needs.dev.outputs.check_passed != 'true'
    uses: ./.github/workflows/agent-dev.yml
    with:
      key: ${{ github.event.client_payload.key || inputs.key }}
      model: ${{ needs.read.outputs.escalate_model }}
      mode: escalate
      context_from: dev
      out: devx
    secrets:
      CLAUDE_CODE_OAUTH_TOKEN: ${{ secrets.CLAUDE_CODE_OAUTH_TOKEN }}

  # Decide which Dev result to use; stop early on "no changes" or a check that still fails.
  gate:
    name: "Check result"
    needs: [read, dev, dev_escalate]
    if: ${{ !cancelled() && needs.dev.result == 'success' }}
    runs-on: ubuntu-latest
    timeout-minutes: 10
    outputs:
      outcome: ${{ steps.g.outputs.outcome }}
      devpatch: ${{ steps.g.outputs.devpatch }}
      reason: ${{ steps.g.outputs.reason }}
    steps:
      - uses: actions/checkout@v6
        with:
          persist-credentials: false
      - uses: actions/download-artifact@v7
        with:
          pattern: t2s-dev*
          merge-multiple: true
          path: .t2s/in
      - name: Decide
        id: g
        env:
          JIRA_BASE_URL: ${{ secrets.JIRA_BASE_URL }}
          JIRA_EMAIL: ${{ secrets.JIRA_EMAIL }}
          JIRA_API_TOKEN: ${{ secrets.JIRA_API_TOKEN }}
          D_CHANGED: ${{ needs.dev.outputs.changed }}
          D_PASS: ${{ needs.dev.outputs.check_passed }}
          X_RESULT: ${{ needs.dev_escalate.result }}
          X_CHANGED: ${{ needs.dev_escalate.outputs.changed }}
          X_PASS: ${{ needs.dev_escalate.outputs.check_passed }}
        run: |
          set -euo pipefail
          source .github/scripts/t2s.sh
          source .github/scripts/jira.sh
          if [ "$D_CHANGED" != "true" ]; then
            echo "outcome=nochange" >> "$GITHUB_OUTPUT"
            jira_comment "$KEY" "ℹ️ The Dev agent made no changes. Its notes:
          {noformat}
          $(head -c 6000 .t2s/in/dev-summary.md)
          {noformat}
          Add details to the ticket, then move it to *$(cfg '.jira.statuses.ready' 'Ready for Dev')* again."
            jira_move "$KEY" "$(cfg '.jira.statuses.refining')"
            exit 0
          fi
          if [ "$D_PASS" = "true" ]; then
            echo "outcome=ok" >> "$GITHUB_OUTPUT"; echo "devpatch=dev" >> "$GITHUB_OUTPUT"; exit 0
          fi
          if [ "$X_RESULT" = "success" ] && [ "$X_CHANGED" = "true" ] && [ "$X_PASS" = "true" ]; then
            echo "outcome=ok" >> "$GITHUB_OUTPUT"; echo "devpatch=devx" >> "$GITHUB_OUTPUT"; exit 0
          fi
          echo "outcome=failed" >> "$GITHUB_OUTPUT"
          echo "reason=the change still failed the check after a retry with a stronger model" >> "$GITHUB_OUTPUT"
          for f in devx-check.log dev-check.log; do
            if [ -s ".t2s/in/$f" ]; then
              jira_comment "$KEY" "❌ The change failed the check. Last lines:
          {noformat}
          $(tail -c 4000 ".t2s/in/$f")
          {noformat}"
              break
            fi
          done
          exit 1

      - name: "Slack: no changes"
        if: steps.g.outputs.outcome == 'nochange'
        uses: ./.github/actions/slack
        with:
          token: ${{ secrets.SLACK_BOT_TOKEN }}
          user: ${{ secrets.SLACK_USER_ID }}
          text: ":information_source: Claude made no changes for *${{ env.KEY }}* (notes are on the ticket) · ${{ env.RUN_URL }}"

  qa:
    name: "QA (${{ needs.read.outputs.qa_model }})"
    needs: [read, after_ba, gate]
    if: ${{ !cancelled() && needs.gate.outputs.outcome == 'ok' && needs.read.outputs.mode == 'adlc' }}
    uses: ./.github/workflows/agent-qa.yml
    with:
      key: ${{ github.event.client_payload.key || inputs.key }}
      model: ${{ needs.read.outputs.qa_model }}
      depth: ${{ needs.read.outputs.run_build == 'true' && needs.read.outputs.qa_depth || needs.after_ba.outputs.qa_depth }}
      round: "1"
      base: ${{ needs.gate.outputs.devpatch }}
      out: qa
    secrets:
      CLAUDE_CODE_OAUTH_TOKEN: ${{ secrets.CLAUDE_CODE_OAUTH_TOKEN }}

  dev_rework:
    name: "Dev rework (${{ needs.read.outputs.run_build == 'true' && needs.read.outputs.dev_model || needs.after_ba.outputs.dev_model }})"
    needs: [read, after_ba, gate, qa]
    if: ${{ !cancelled() && needs.qa.result == 'success' && needs.qa.outputs.result == 'FAIL' && needs.read.outputs.max_rework == '1' }}
    uses: ./.github/workflows/agent-dev.yml
    with:
      key: ${{ github.event.client_payload.key || inputs.key }}
      model: ${{ needs.read.outputs.run_build == 'true' && needs.read.outputs.dev_model || needs.after_ba.outputs.dev_model }}
      mode: rework
      base: "${{ needs.gate.outputs.devpatch }} qa"
      context_from: qa
      out: devr
    secrets:
      CLAUDE_CODE_OAUTH_TOKEN: ${{ secrets.CLAUDE_CODE_OAUTH_TOKEN }}

  qa_recheck:
    name: "QA recheck (${{ needs.read.outputs.qa_model }})"
    needs: [read, after_ba, gate, dev_rework]
    if: ${{ !cancelled() && needs.dev_rework.result == 'success' && needs.dev_rework.outputs.check_passed == 'true' }}
    uses: ./.github/workflows/agent-qa.yml
    with:
      key: ${{ github.event.client_payload.key || inputs.key }}
      model: ${{ needs.read.outputs.qa_model }}
      depth: ${{ needs.read.outputs.run_build == 'true' && needs.read.outputs.qa_depth || needs.after_ba.outputs.qa_depth }}
      round: "2"
      base: "${{ needs.gate.outputs.devpatch }} qa devr"
      out: qar
    secrets:
      CLAUDE_CODE_OAUTH_TOKEN: ${{ secrets.CLAUDE_CODE_OAUTH_TOKEN }}

  # ── Push the branch and open (or update) the pull request. No AI here. ──────────────────
  publish:
    name: "Pull request"
    needs: [read, gate, qa, dev_rework, qa_recheck]
    if: ${{ !cancelled() && needs.gate.outputs.outcome == 'ok' }}
    runs-on: ubuntu-latest
    timeout-minutes: 15
    permissions:
      contents: write
      pull-requests: write
    outputs:
      patches: ${{ steps.plan.outputs.patches }}
      qa: ${{ steps.plan.outputs.qa }}
      pr_url: ${{ steps.pr.outputs.url }}
      branch: ${{ steps.push.outputs.branch }}
      sha: ${{ steps.push.outputs.sha }}
      reason: ${{ steps.plan.outputs.reason }}
    steps:
      - uses: actions/checkout@v6
        with:
          persist-credentials: false
      - uses: actions/download-artifact@v7
        with:
          pattern: t2s-*
          merge-multiple: true
          path: .t2s/in

      - name: Choose what goes into the pull request
        id: plan
        env:
          MODE: ${{ needs.read.outputs.mode }}
          DP: ${{ needs.gate.outputs.devpatch }}
          QA_RES: ${{ needs.qa.result }}
          QA: ${{ needs.qa.outputs.result }}
          R_RES: ${{ needs.dev_rework.result }}
          R_PASS: ${{ needs.dev_rework.outputs.check_passed }}
          RC_RES: ${{ needs.qa_recheck.result }}
          RC: ${{ needs.qa_recheck.outputs.result }}
        run: |
          set -euo pipefail
          patches="$DP"; qa="none"; summary="$DP"
          if [ "$MODE" = "adlc" ]; then
            if [ "$QA_RES" != "success" ]; then qa="ERROR"
            elif [ "$QA" = "PASS" ]; then patches="$DP qa"; qa="PASS"
            elif [ "$R_RES" = "success" ] && [ "$R_PASS" = "true" ] && [ "$RC_RES" = "success" ]; then
              patches="$DP qa devr qar"; qa="$RC"; summary="devr"
            else patches="$DP qa"; qa="FAIL"; fi
          fi
          echo "patches=$patches" >> "$GITHUB_OUTPUT"
          echo "qa=$qa" >> "$GITHUB_OUTPUT"
          echo "summary=$summary" >> "$GITHUB_OUTPUT"
          echo "Patches: $patches · QA: $qa"

      - name: Apply, guard and commit
        env:
          PATCHES: ${{ steps.plan.outputs.patches }}
          TITLE: ${{ needs.read.outputs.title }}
        run: |
          set -euo pipefail
          source .github/scripts/t2s.sh
          echo ".t2s/" >> .git/info/exclude
          orig=$(git rev-parse HEAD)
          # shellcheck disable=SC2086
          apply_patches .t2s/in $PATCHES
          re=$(cfg '.paths.protected' '^\.github/')
          bad=$(git diff --name-only "$orig" HEAD | grep -E "$re" || true)
          [ -z "$bad" ] || { echo "::error::Protected files changed:"; echo "$bad"; exit 1; }
          # One commit for the whole change, with a readable message.
          git reset -q --soft "$orig"
          git commit -q -m "$KEY: $TITLE" -m "Made by ticket-to-ship agents. Run: $RUN_URL"
          git show --stat --oneline HEAD | head -40

      - name: Push the branch
        id: push
        env:
          GH_TOKEN: ${{ github.token }}
        run: |
          set -euo pipefail
          branch="claude/$KEY"
          gh auth setup-git
          git push -f origin "HEAD:refs/heads/$branch"
          echo "branch=$branch" >> "$GITHUB_OUTPUT"
          echo "sha=$(git rev-parse HEAD)" >> "$GITHUB_OUTPUT"

      - name: Open or update the pull request
        id: pr
        env:
          GH_TOKEN: ${{ github.token }}
          TITLE: ${{ needs.read.outputs.title }}
          QA: ${{ steps.plan.outputs.qa }}
          SUMMARY: ${{ steps.plan.outputs.summary }}
          BRANCH: ${{ steps.push.outputs.branch }}
        run: |
          set -euo pipefail
          source .github/scripts/t2s.sh
          base=$(gh repo view "$GITHUB_REPOSITORY" --json defaultBranchRef -q .defaultBranchRef.name)
          {
            cat ".t2s/in/${SUMMARY}-summary.md"
            echo; echo "---"
            echo "Jira: **$KEY** · QA: **$QA** · [Run]($RUN_URL)"
            echo; echo "_Opened by ticket-to-ship. Review it and merge it yourself; nothing merges automatically._"
          } > "$RUNNER_TEMP/body.md"
          draft=""; [ "$QA" = "PASS" ] || [ "$QA" = "none" ] || draft="--draft"
          url=$(gh pr list --head "$BRANCH" --state open --json url -q '.[0].url' || true)
          if [ -n "$url" ]; then
            gh pr edit "$url" --title "$KEY: $TITLE" --body-file "$RUNNER_TEMP/body.md" >/dev/null
          else
            # shellcheck disable=SC2086
            url=$(gh pr create --base "$base" --head "$BRANCH" --title "$KEY: $TITLE" --body-file "$RUNNER_TEMP/body.md" $draft) || {
              echo "::error::Could not open the pull request. Allow it in Settings → Actions → General → Workflow permissions."
              exit 1
            }
          fi
          echo "url=$url" >> "$GITHUB_OUTPUT"
          for r in qar qa; do
            if [ -s ".t2s/in/$r-report.md" ]; then gh pr comment "$url" --body-file ".t2s/in/$r-report.md" >/dev/null || true; break; fi
          done

  review:
    name: "Review (${{ needs.read.outputs.review_model }})"
    needs: [read, publish]
    if: ${{ !cancelled() && needs.publish.result == 'success' && needs.read.outputs.mode == 'adlc' }}
    uses: ./.github/workflows/agent-review.yml
    with:
      key: ${{ github.event.client_payload.key || inputs.key }}
      model: ${{ needs.read.outputs.review_model }}
      base: ${{ needs.publish.outputs.patches }}
    secrets:
      CLAUDE_CODE_OAUTH_TOKEN: ${{ secrets.CLAUDE_CODE_OAUTH_TOKEN }}

  build:
    name: "Test build"
    needs: [read, publish]
    if: ${{ !cancelled() && needs.publish.result == 'success' && needs.read.outputs.build_enabled == 'true' }}
    uses: ./.github/workflows/build.yml
    with:
      ref: ${{ needs.publish.outputs.sha }}
      jira_key: ${{ github.event.client_payload.key || inputs.key }}
      notify: false
    secrets: inherit

  # ── One summary in Jira, on the PR and in Slack ──────────────────────────────────────────
  finish:
    name: "Summary"
    needs: [read, publish, review, build]
    if: ${{ !cancelled() && needs.publish.result == 'success' }}
    runs-on: ubuntu-latest
    timeout-minutes: 10
    permissions:
      contents: read
      pull-requests: write
    env:
      JIRA_BASE_URL: ${{ secrets.JIRA_BASE_URL }}
      JIRA_EMAIL: ${{ secrets.JIRA_EMAIL }}
      JIRA_API_TOKEN: ${{ secrets.JIRA_API_TOKEN }}
      PR: ${{ needs.publish.outputs.pr_url }}
      QA: ${{ needs.publish.outputs.qa }}
      VERDICT: ${{ needs.review.outputs.verdict || (needs.review.result == 'skipped' && 'not run' || 'review failed') }}
      BUILD: ${{ needs.build.result == 'success' && needs.build.outputs.artifact_url || (needs.build.result == 'skipped' && 'off' || 'failed') }}
    steps:
      - uses: actions/checkout@v6
        with:
          persist-credentials: false
      - uses: actions/download-artifact@v7
        if: needs.review.result == 'success'
        with:
          name: t2s-review
          path: .t2s/in
      - name: Summary
        id: s
        env:
          GH_TOKEN: ${{ github.token }}
        run: |
          source .github/scripts/t2s.sh
          source .github/scripts/jira.sh
          [ -s .t2s/in/review.md ] && gh pr comment "$PR" --body-file .t2s/in/review.md >/dev/null || true
          ok=true
          { [ "$QA" = "PASS" ] || [ "$QA" = "none" ]; } || ok=false
          [ "$VERDICT" = "LOOKS GOOD" ] || [ "$VERDICT" = "not run" ] || ok=false
          [[ "$BUILD" == http* ]] || [ "$BUILD" = "off" ] || ok=false
          echo "ok=$ok" >> "$GITHUB_OUTPUT"
          b="$BUILD"; [[ "$BUILD" == http* ]] && b="[download|$BUILD]"
          jira_comment "$KEY" "$( [ "$ok" = true ] && echo '✅' || echo '⚠️' ) Pull request: $PR
          QA: *$QA* · Review: *$VERDICT* · Test build: $b
          Review the pull request and merge it yourself."
          jira_move "$KEY" "$(cfg '.jira.statuses.in_review')"
      - name: "Slack: summary"
        uses: ./.github/actions/slack
        with:
          token: ${{ secrets.SLACK_BOT_TOKEN }}
          user: ${{ secrets.SLACK_USER_ID }}
          text: >-
            ${{ steps.s.outputs.ok == 'true' && ':white_check_mark:' || ':warning:' }}
            *${{ env.KEY }}*: ${{ needs.read.outputs.title }}
            · PR ${{ env.PR }} · QA *${{ env.QA }}* · Review *${{ env.VERDICT }}* · Build ${{ env.BUILD }}

  # ── Anything failed: tell Jira and Slack once ────────────────────────────────────────────
  failed:
    name: "Report failure"
    needs: [read, ba, after_ba, dev, dev_escalate, gate, qa, dev_rework, qa_recheck, publish, review, build, finish]
    if: ${{ failure() }}
    runs-on: ubuntu-latest
    timeout-minutes: 5
    env:
      WHY: ${{ needs.gate.outputs.reason || 'a step failed' }}
    steps:
      - uses: actions/checkout@v6
        with:
          persist-credentials: false
      - name: "Jira: could not finish"
        env:
          JIRA_BASE_URL: ${{ secrets.JIRA_BASE_URL }}
          JIRA_EMAIL: ${{ secrets.JIRA_EMAIL }}
          JIRA_API_TOKEN: ${{ secrets.JIRA_API_TOKEN }}
        run: |
          source .github/scripts/jira.sh
          jira_comment "$KEY" "❌ ticket-to-ship could not finish: $WHY. A person needs to look. [Run|$RUN_URL]"
      - name: "Slack: failed"
        uses: ./.github/actions/slack
        with:
          token: ${{ secrets.SLACK_BOT_TOKEN }}
          user: ${{ secrets.SLACK_USER_ID }}
          text: ":x: *${{ env.KEY }}* needs a human: ${{ env.WHY }} · ${{ env.RUN_URL }}"
````
