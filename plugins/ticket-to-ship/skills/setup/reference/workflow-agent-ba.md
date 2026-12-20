# `.github/workflows/agent-ba.yml`

The BA agent (read-only). Write it unchanged.

No placeholders.

Write everything inside the fence below to `.github/workflows/agent-ba.yml`, exactly.

````yaml
name: "agent: BA"

# Reusable. Turns the ticket into a spec with acceptance criteria, or one question.
# Read-only: Claude gets Read, Glob and Grep only. Called by ticket.yml.
on:
  workflow_call:
    inputs:
      key: { type: string, required: true }
      model: { type: string, required: true }
      may_ask: { type: string, default: "true" }
      asked: { type: string, default: "0" }
    secrets:
      CLAUDE_CODE_OAUTH_TOKEN: { required: true }
    outputs:
      decision: { value: "${{ jobs.ba.outputs.decision }}" }
      size: { value: "${{ jobs.ba.outputs.size }}" }
      risk: { value: "${{ jobs.ba.outputs.risk }}" }

permissions:
  contents: read

jobs:
  ba:
    runs-on: ubuntu-latest
    timeout-minutes: 20
    outputs:
      decision: ${{ steps.parse.outputs.decision }}
      size: ${{ steps.parse.outputs.size }}
      risk: ${{ steps.parse.outputs.risk }}
    env:
      MODEL: ${{ inputs.model }}
    steps:
      - uses: actions/checkout@v6
        with:
          persist-credentials: false

      - uses: actions/download-artifact@v7
        with:
          pattern: t2s-ticket
          merge-multiple: true
          path: .t2s/in

      - name: Prepare context
        env:
          MAY_ASK: ${{ inputs.may_ask }}
          ASKED: ${{ inputs.asked }}
        run: |
          set -euo pipefail
          echo ".t2s/" >> .git/info/exclude
          cp .t2s/in/ticket.md .t2s/ticket.md
          {
            echo "Questions already asked on this ticket: ${ASKED}"
            if [ "$MAY_ASK" = "true" ]; then echo "You may ask one question if it is really needed."
            else echo "You may NOT ask another question: write the spec and list your assumptions."; fi
          } > .t2s/context.md

      - name: Install Claude Code
        run: npm install -g @anthropic-ai/claude-code

      - name: BA agent
        env:
          CLAUDE_CODE_OAUTH_TOKEN: ${{ secrets.CLAUDE_CODE_OAUTH_TOKEN }}
        run: |
          set -o pipefail
          source .github/scripts/t2s.sh
          model_ok "$MODEL" || { echo "::error::Invalid model '$MODEL'"; exit 1; }
          claude_token
          claude -p "$(cat .github/claude/ba.md)" --model "$MODEL" \
            --allowedTools "Read,Glob,Grep" \
            --disallowedTools "Edit,Write,Bash,WebFetch,WebSearch,NotebookEdit" \
            --max-turns 40 --output-format json > "$RUNNER_TEMP/ba.json" || true
          claude_result "$RUNNER_TEMP/ba.json" .t2s/ba-raw.md || { echo "::error::BA agent did not finish"; cat .t2s/ba-raw.md; exit 1; }
          cat .t2s/ba-raw.md

      - name: Read the answer
        id: parse
        run: |
          set -euo pipefail
          source .github/scripts/t2s.sh
          mkdir -p .t2s/out
          if grep -qm1 '^QUESTION:' .t2s/ba-raw.md; then
            line_value QUESTION .t2s/ba-raw.md > .t2s/out/ba-question.md
            echo "decision=question" >> "$GITHUB_OUTPUT"; echo "size=" >> "$GITHUB_OUTPUT"; echo "risk=" >> "$GITHUB_OUTPUT"
          elif grep -qm1 '^\[ticket-to-ship:spec\]' .t2s/ba-raw.md; then
            sed -n '/^\[ticket-to-ship:spec\]/,$p' .t2s/ba-raw.md | sed '/^```/d' > .t2s/out/ba-spec.md
            size=$(line_value SIZE .t2s/out/ba-spec.md | tr -cd 'SML' | cut -c1); [[ "$size" =~ ^[SML]$ ]] || size=M
            risk=$(line_value RISK .t2s/out/ba-spec.md | awk '{print tolower($1)}'); [[ "$risk" =~ ^(low|high)$ ]] || risk=high
            echo "decision=spec" >> "$GITHUB_OUTPUT"; echo "size=$size" >> "$GITHUB_OUTPUT"; echo "risk=$risk" >> "$GITHUB_OUTPUT"
          else
            echo "::error::The BA answer had neither a spec nor a question"; exit 1
          fi

      - uses: actions/upload-artifact@v6
        with:
          name: t2s-ba
          path: .t2s/out/
          retention-days: 7
````
