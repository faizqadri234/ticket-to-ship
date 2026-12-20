# `.github/workflows/release-notes.yml`

Manual workflow: user-facing release notes and a draft GitHub release. Write it unchanged.

No placeholders.

Write everything inside the fence below to `.github/workflows/release-notes.yml`, exactly.

````yaml
name: release notes

# By hand: Actions → release notes → Run workflow → version (e.g. 1.4.0).
# Writes user-facing notes from the commits since the last tag and creates a DRAFT release.
on:
  workflow_dispatch:
    inputs:
      version: { description: "New version, e.g. 1.4.0", required: true }

permissions:
  contents: read

jobs:
  notes:
    runs-on: ubuntu-latest
    timeout-minutes: 20
    steps:
      - uses: actions/checkout@v6
        with:
          fetch-depth: 0
          persist-credentials: false

      - name: Collect the commits
        id: c
        env:
          VERSION: ${{ inputs.version }}
        run: |
          set -euo pipefail
          [[ "$VERSION" =~ ^v?[0-9]+(\.[0-9]+){1,3}([.-][A-Za-z0-9.]+)?$ ]] || { echo "::error::'$VERSION' is not a version"; exit 1; }
          tag="v${VERSION#v}"; echo "tag=$tag" >> "$GITHUB_OUTPUT"
          prev=$(git describe --tags --abbrev=0 2>/dev/null || true)
          range="${prev:+$prev..}HEAD"
          mkdir -p .t2s; echo ".t2s/" >> .git/info/exclude
          printf 'New version: %s\nPrevious tag: %s\n' "$tag" "${prev:-none (first release)}" > .t2s/meta.md
          git log "$range" --no-merges --format='--- %h %an%n%s%n%b' | head -c 60000 > .t2s/commits.md
          [ -s .t2s/commits.md ] || echo "(no commits)" > .t2s/commits.md

      - name: Install Claude Code
        run: npm install -g @anthropic-ai/claude-code

      - name: Release-notes agent
        env:
          CLAUDE_CODE_OAUTH_TOKEN: ${{ secrets.CLAUDE_CODE_OAUTH_TOKEN }}
        run: |
          set -o pipefail
          source .github/scripts/t2s.sh
          MODEL=$(cfg_model '.models.release' haiku)
          claude_token
          claude -p "$(cat .github/claude/release.md)" --model "$MODEL" \
            --allowedTools "Read,Glob,Grep" \
            --disallowedTools "Edit,Write,Bash,WebFetch,WebSearch,NotebookEdit" \
            --max-turns 20 --output-format json > "$RUNNER_TEMP/notes.json" || true
          claude_result "$RUNNER_TEMP/notes.json" "$RUNNER_TEMP/notes.md" || { echo "::error::The agent did not finish"; exit 1; }
          cat "$RUNNER_TEMP/notes.md"

      - uses: actions/upload-artifact@v6
        with:
          name: release-notes
          path: ${{ runner.temp }}/notes.md

  draft:
    needs: notes
    runs-on: ubuntu-latest
    timeout-minutes: 10
    permissions:
      contents: write
    steps:
      - uses: actions/checkout@v6
        with:
          persist-credentials: false
      - uses: actions/download-artifact@v7
        with:
          name: release-notes
          path: .t2s
      - name: Create the draft release
        id: r
        env:
          GH_TOKEN: ${{ github.token }}
          VERSION: ${{ inputs.version }}
        run: |
          set -euo pipefail
          tag="v${VERSION#v}"
          url=$(gh release create "$tag" --draft --title "$tag" --notes-file .t2s/notes.md --target "$GITHUB_SHA")
          echo "url=$url" >> "$GITHUB_OUTPUT"
      - name: "Slack: draft ready"
        uses: ./.github/actions/slack
        with:
          token: ${{ secrets.SLACK_BOT_TOKEN }}
          user: ${{ secrets.SLACK_USER_ID }}
          text: ":memo: Draft release notes for *${{ inputs.version }}* are ready to review · ${{ steps.r.outputs.url }}"
````
