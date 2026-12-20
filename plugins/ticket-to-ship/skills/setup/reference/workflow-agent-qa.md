# `.github/workflows/agent-qa.yml`

The QA agent (test files only). Replace the toolchain placeholder with the same setup steps as in `build.yml`.

| Placeholder | Replace with |
|---|---|
| `# __TOOLCHAIN_SETUP__` | Steps that install the language toolchain (e.g. `actions/setup-node@v4` + `npm ci`). Same in every file that has it. |

Write everything inside the fence below to `.github/workflows/agent-qa.yml`, exactly.

````yaml
name: "agent: QA"

# Reusable. Checks the Dev change against the acceptance criteria, independently.
# Claude may change test files only (enforced below) and run the test command by its exact path.
# Hands back a patch with the tests and a report; read-only repository access.
on:
  workflow_call:
    inputs:
      key: { type: string, required: true }
      model: { type: string, required: true }
      depth: { type: string, default: "full" }      # light | full
      round: { type: string, default: "1" }
      base: { type: string, required: true }        # patch names to apply first, in order
      out: { type: string, required: true }         # e.g. qa
    secrets:
      CLAUDE_CODE_OAUTH_TOKEN: { required: true }
    outputs:
      result: { value: "${{ jobs.qa.outputs.result }}" }

permissions:
  contents: read

jobs:
  qa:
    runs-on: ubuntu-latest
    timeout-minutes: 45
    outputs:
      result: ${{ steps.parse.outputs.result }}
    env:
      MODEL: ${{ inputs.model }}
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
          DEPTH: ${{ inputs.depth }}
          ROUND: ${{ inputs.round }}
        run: |
          set -euo pipefail
          source .github/scripts/t2s.sh
          echo ".t2s/" >> .git/info/exclude
          orig=$(git rev-parse HEAD)
          # shellcheck disable=SC2086
          apply_patches .t2s/in $BASE
          git diff "$orig" HEAD > .t2s/diff.patch
          stage_inputs
          [[ "$DEPTH" =~ ^(light|full)$ ]] || DEPTH=full
          printf 'QA depth: %s\nRound: %s\n' "$DEPTH" "$ROUND" > .t2s/context.md

      # __TOOLCHAIN_SETUP__

      - name: Install Claude Code
        run: npm install -g @anthropic-ai/claude-code

      - name: QA agent
        env:
          CLAUDE_CODE_OAUTH_TOKEN: ${{ secrets.CLAUDE_CODE_OAUTH_TOKEN }}
        run: |
          set -o pipefail
          source .github/scripts/t2s.sh
          model_ok "$MODEL" || { echo "::error::Invalid model '$MODEL'"; exit 1; }
          TEST=$(cfg '.commands.test' "$(cfg '.commands.check')")
          safe_cmd_path "$TEST" || { echo "::error::commands.test '$TEST' is not an executable script in the repo"; exit 1; }
          claude_token
          claude -p "$(cat .github/claude/qa.md)" --model "$MODEL" \
            --allowedTools "Read,Edit,Write,Glob,Grep,Bash($TEST)" \
            --disallowedTools "WebFetch,WebSearch,NotebookEdit" \
            --max-turns 60 --output-format json > "$RUNNER_TEMP/qa.json" || true
          mkdir -p .t2s/out
          claude_result "$RUNNER_TEMP/qa.json" ".t2s/out/${OUT}-report.md" \
            || { echo "::error::QA agent did not finish"; cat ".t2s/out/${OUT}-report.md"; exit 1; }
          sed -i '/^```/d' ".t2s/out/${OUT}-report.md"
          cat ".t2s/out/${OUT}-report.md"

      - name: Guard test-only changes
        run: |
          source .github/scripts/t2s.sh
          guard_tests_only
          guard_protected

      - name: Run the tests on QA's result
        id: tests
        run: |
          source .github/scripts/t2s.sh
          TEST=$(cfg '.commands.test' "$(cfg '.commands.check')")
          if "./${TEST#./}" > ".t2s/out/${OUT}-tests.log" 2>&1; then echo "passed=true" >> "$GITHUB_OUTPUT"
          else echo "passed=false" >> "$GITHUB_OUTPUT"; fi
          tail -40 ".t2s/out/${OUT}-tests.log"

      - name: Read the result and make the patch
        id: parse
        env:
          TESTS_PASSED: ${{ steps.tests.outputs.passed }}
        run: |
          set -euo pipefail
          source .github/scripts/t2s.sh
          r=$(line_value QA ".t2s/out/${OUT}-report.md" | awk '{print toupper($1)}')
          [ "$r" = "PASS" ] || r=FAIL
          if [ "$TESTS_PASSED" != "true" ] && [ "$r" = "PASS" ]; then
            r=FAIL
            printf '\n> The workflow ran the test command after QA and it failed, so the result is FAIL.\n' >> ".t2s/out/${OUT}-report.md"
          fi
          echo "result=$r" >> "$GITHUB_OUTPUT"
          make_patch ".t2s/out/${OUT}.patch"
          git diff --cached --stat

      - uses: actions/upload-artifact@v6
        with:
          name: t2s-${{ inputs.out }}
          path: .t2s/out/
          retention-days: 7
````
