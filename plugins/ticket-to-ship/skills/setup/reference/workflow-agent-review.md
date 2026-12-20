# `.github/workflows/agent-review.yml`

The review agent (read-only). Write it unchanged.

No placeholders.

Write everything inside the fence below to `.github/workflows/agent-review.yml`, exactly.

````yaml
name: "agent: Review"

# Reusable. Reviews the final change (Dev + QA tests). Read-only: Read, Glob, Grep.
on:
  workflow_call:
    inputs:
      key: { type: string, required: true }
      model: { type: string, required: true }
      base: { type: string, required: true }        # the patches that make up the pull request, in order
    secrets:
      CLAUDE_CODE_OAUTH_TOKEN: { required: true }
    outputs:
      verdict: { value: "${{ jobs.review.outputs.verdict }}" }

permissions:
  contents: read

jobs:
  review:
    runs-on: ubuntu-latest
    timeout-minutes: 20
    outputs:
      verdict: ${{ steps.parse.outputs.verdict }}
    env:
      MODEL: ${{ inputs.model }}
    steps:
      - uses: actions/checkout@v6
        with:
          persist-credentials: false

      - uses: actions/download-artifact@v7
        with:
          pattern: t2s-*
          merge-multiple: true
          path: .t2s/in

      - name: Prepare the change
        env:
          BASE: ${{ inputs.base }}
        run: |
          set -euo pipefail
          source .github/scripts/t2s.sh
          echo ".t2s/" >> .git/info/exclude
          orig=$(git rev-parse HEAD)
          # shellcheck disable=SC2086
          apply_patches .t2s/in $BASE
          git diff "$orig" HEAD > .t2s/diff.patch
          git diff --stat "$orig" HEAD > .t2s/stat.txt
          stage_inputs
          # The latest QA report, if QA ran.
          for r in qar qa; do
            if [ -s ".t2s/in/$r-report.md" ]; then cp ".t2s/in/$r-report.md" .t2s/qa-report.md; break; fi
          done
          [ -f .t2s/qa-report.md ] || echo "QA did not run for this change." > .t2s/qa-report.md

      - name: Install Claude Code
        run: npm install -g @anthropic-ai/claude-code

      - name: Review agent
        env:
          CLAUDE_CODE_OAUTH_TOKEN: ${{ secrets.CLAUDE_CODE_OAUTH_TOKEN }}
        run: |
          set -o pipefail
          source .github/scripts/t2s.sh
          model_ok "$MODEL" || { echo "::error::Invalid model '$MODEL'"; exit 1; }
          claude_token
          claude -p "$(cat .github/claude/review.md)" --model "$MODEL" \
            --allowedTools "Read,Glob,Grep" \
            --disallowedTools "Edit,Write,Bash,WebFetch,WebSearch,NotebookEdit" \
            --max-turns 40 --output-format json > "$RUNNER_TEMP/review.json" || true
          mkdir -p .t2s/out
          claude_result "$RUNNER_TEMP/review.json" .t2s/out/review.md \
            || { echo "::error::Review agent did not finish"; cat .t2s/out/review.md; exit 1; }
          sed -i '/^```/d' .t2s/out/review.md
          cat .t2s/out/review.md

      - name: Read the verdict
        id: parse
        run: |
          source .github/scripts/t2s.sh
          v=$(line_value VERDICT .t2s/out/review.md)
          case "$v" in "LOOKS GOOD"*) v="LOOKS GOOD" ;; *) v="NEEDS CHANGES" ;; esac
          echo "verdict=$v" >> "$GITHUB_OUTPUT"

      - uses: actions/upload-artifact@v6
        with:
          name: t2s-review
          path: .t2s/out/
          retention-days: 7
````
