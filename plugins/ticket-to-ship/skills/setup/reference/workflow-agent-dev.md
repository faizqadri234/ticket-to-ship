# `.github/workflows/agent-dev.yml`

The Dev agent. Replace the toolchain placeholder with the same setup steps as in `build.yml`.

| Placeholder | Replace with |
|---|---|
| `# __TOOLCHAIN_SETUP__` | Steps that install the language toolchain (e.g. `actions/setup-node@v4` + `npm ci`). Same in every file that has it. |

Write everything inside the fence below to `.github/workflows/agent-dev.yml`, exactly.

````yaml
name: "agent: Dev"

# Reusable. Claude changes the code, then the check command runs. Hands back a patch
# (artifact t2s-<out>): this job has read-only repository access and never pushes.
# Claude gets Read, Edit, Write, Glob, Grep and the check command by its exact path.
on:
  workflow_call:
    inputs:
      key: { type: string, required: true }
      model: { type: string, required: true }
      mode: { type: string, default: "first" }        # first | escalate | rework
      base: { type: string, default: "" }             # patch names to apply first, in order
      context_from: { type: string, default: "" }     # artifact whose check log / QA report to show
      out: { type: string, required: true }           # name of this patch, e.g. dev
    secrets:
      CLAUDE_CODE_OAUTH_TOKEN: { required: true }
    outputs:
      check_passed: { value: "${{ jobs.dev.outputs.check_passed }}" }
      changed: { value: "${{ jobs.dev.outputs.changed }}" }

permissions:
  contents: read

jobs:
  dev:
    runs-on: ubuntu-latest
    timeout-minutes: 60
    outputs:
      check_passed: ${{ steps.check.outputs.passed }}
      changed: ${{ steps.patch.outputs.changed }}
    env:
      MODEL: ${{ inputs.model }}
      MODE: ${{ inputs.mode }}
      OUT: ${{ inputs.out }}
    steps:
      - uses: actions/checkout@v6
        with:
          persist-credentials: false

      - uses: actions/download-artifact@v7
        with:
          pattern: t2s-*
          merge-multiple: true
          path: .t2s/in

      - name: Prepare the work tree and context
        env:
          BASE: ${{ inputs.base }}
          CTX: ${{ inputs.context_from }}
        run: |
          set -euo pipefail
          source .github/scripts/t2s.sh
          echo ".t2s/" >> .git/info/exclude
          # shellcheck disable=SC2086
          apply_patches .t2s/in $BASE
          git rev-parse HEAD > .t2s/base-sha
          stage_inputs
          case "$MODE" in
            first)    echo "This is the first attempt." > .t2s/context.md ;;
            escalate) cp ".t2s/in/${CTX}-check.log" .t2s/check.log
                      echo "Retry: the previous attempt's change failed the check command. Its output is in .t2s/check.log. Start from the ticket and spec again and make the check pass." > .t2s/context.md ;;
            rework)   cp ".t2s/in/${CTX}-report.md" .t2s/qa-report.md
                      echo "Rework: QA tested your change against the acceptance criteria and found problems, listed in .t2s/qa-report.md. Fix the app code so the failing criteria pass. Do not weaken or delete QA's tests." > .t2s/context.md ;;
            *) echo "::error::Unknown mode $MODE"; exit 1 ;;
          esac

      # __TOOLCHAIN_SETUP__

      - name: Install Claude Code
        run: npm install -g @anthropic-ai/claude-code

      - name: Dev agent
        env:
          CLAUDE_CODE_OAUTH_TOKEN: ${{ secrets.CLAUDE_CODE_OAUTH_TOKEN }}
        run: |
          set -o pipefail
          source .github/scripts/t2s.sh
          model_ok "$MODEL" || { echo "::error::Invalid model '$MODEL'"; exit 1; }
          CHECK=$(cfg '.commands.check')
          safe_cmd_path "$CHECK" || { echo "::error::commands.check '$CHECK' is not an executable script in the repo"; exit 1; }
          claude_token
          claude -p "$(cat .github/claude/dev.md)" --model "$MODEL" \
            --allowedTools "Read,Edit,Write,Glob,Grep,Bash($CHECK)" \
            --disallowedTools "WebFetch,WebSearch,NotebookEdit" \
            --max-turns 80 --output-format json > "$RUNNER_TEMP/dev.json" || true
          mkdir -p .t2s/out
          claude_result "$RUNNER_TEMP/dev.json" ".t2s/out/${OUT}-summary.md" \
            || { echo "::error::Dev agent did not finish"; cat ".t2s/out/${OUT}-summary.md"; exit 1; }
          cat ".t2s/out/${OUT}-summary.md"

      - name: Guard protected files
        run: |
          source .github/scripts/t2s.sh
          guard_protected

      - name: Run the check
        id: check
        run: |
          source .github/scripts/t2s.sh
          CHECK=$(cfg '.commands.check')
          if "./${CHECK#./}" > ".t2s/out/${OUT}-check.log" 2>&1; then echo "passed=true" >> "$GITHUB_OUTPUT"
          else echo "passed=false" >> "$GITHUB_OUTPUT"; echo "::warning::The check failed"; fi
          tail -40 ".t2s/out/${OUT}-check.log"

      - name: Make the patch
        id: patch
        run: |
          set -euo pipefail
          source .github/scripts/t2s.sh
          make_patch ".t2s/out/${OUT}.patch"
          if [ -s ".t2s/out/${OUT}.patch" ]; then echo "changed=true" >> "$GITHUB_OUTPUT"; else echo "changed=false" >> "$GITHUB_OUTPUT"; fi
          git diff --cached --stat

      - uses: actions/upload-artifact@v6
        with:
          name: t2s-${{ inputs.out }}
          path: .t2s/out/
          retention-days: 7
````
