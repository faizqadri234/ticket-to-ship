# `.github/workflows/build.yml`

The optional test-build workflow. Write it to `.github/workflows/build.yml`, or merge its `workflow_call` inputs and the message/Slack/Jira steps into an existing build workflow.

| Placeholder | Replace with |
|---|---|
| `__APP_NAME__` | the app's name as shown in Slack |
| `__DEFAULT_BRANCH__` | the default branch, e.g. `main` |
| `__CHECK_CMD__` | the check command, e.g. `tools/ci_check.sh` |
| `__ARTIFACT_PATH__` | the file the build produces, e.g. `build/app-debug.apk` |
| `__ARTIFACT_EXT__` | its extension, e.g. `apk` |
| `# __TOOLCHAIN_SETUP__` | the toolchain steps, as in the fix workflow |
| `# __BUILD_STEPS__` | the debug/test build steps (never release signing keys) |

```yaml
name: Build

# Builds a test artifact, uploads it to the workflow run and DMs the download link on Slack
# (and comments it on the Jira ticket when there is one).
# Runs on pushes to the default branch, on pull requests, by hand, and from claude-fix.yml.
on:
  push:
    branches: [__DEFAULT_BRANCH__]
    # Do not rebuild for automation-only or docs-only pushes.
    paths-ignore: ["**.md", "docs/**", ".github/**", "__CHECK_CMD__"]
  pull_request:
  workflow_dispatch:
  workflow_call:
    inputs:
      ref:
        type: string
        required: true
      jira_key:
        type: string
        default: ""
      title:
        type: string
        default: ""
      pr_url:
        type: string
        default: ""

permissions:
  contents: read

concurrency:
  group: build-${{ inputs.ref || github.ref }}
  cancel-in-progress: true

jobs:
  build:
    runs-on: ubuntu-latest
    timeout-minutes: 45
    env:
      JIRA_BASE_URL: ${{ secrets.JIRA_BASE_URL }}
      JIRA_EMAIL: ${{ secrets.JIRA_EMAIL }}
      JIRA_API_TOKEN: ${{ secrets.JIRA_API_TOKEN }}
      JIRA_KEY: ${{ inputs.jira_key }}
      TITLE: ${{ inputs.title }}
      PR_URL: ${{ inputs.pr_url || github.event.pull_request.html_url }}
      RUN_URL: ${{ github.server_url }}/${{ github.repository }}/actions/runs/${{ github.run_id }}
    steps:
      - uses: actions/checkout@v4
        with:
          ref: ${{ inputs.ref }}
          persist-credentials: false

      # __TOOLCHAIN_SETUP__

      - name: Check
        run: __CHECK_CMD__

      # __BUILD_STEPS__   must produce __ARTIFACT_PATH__ (debug/test-signed only: never real signing keys)

      - name: Name the artifact
        run: |
          set -euo pipefail
          test -s "__ARTIFACT_PATH__" || { echo "::error::No artifact produced"; exit 1; }
          label="${JIRA_KEY:-$(git rev-parse --short HEAD)}"
          name="$(echo "__APP_NAME__" | tr -cd '[:alnum:]')-${label}"
          mkdir -p dist && cp "__ARTIFACT_PATH__" "dist/${name}.__ARTIFACT_EXT__"
          echo "ARTIFACT_NAME=${name}" >> "$GITHUB_ENV"

      - name: Upload
        id: upload
        uses: actions/upload-artifact@v4
        with:
          name: ${{ env.ARTIFACT_NAME }}
          path: dist/${{ env.ARTIFACT_NAME }}.__ARTIFACT_EXT__
          retention-days: 14
          compression-level: 0

      - name: Write the message
        id: msg
        env:
          URL: ${{ steps.upload.outputs.artifact-url }}
          COMMIT_MSG: ${{ github.event.head_commit.message }}
          EVENT: ${{ github.event_name }}
        run: |
          sha=$(git rev-parse --short HEAD)
          if [ -n "$JIRA_KEY" ]; then what="*${JIRA_KEY}*: ${TITLE}"
          elif [ "$EVENT" = "push" ]; then what="*__DEFAULT_BRANCH__* @ \`${sha}\`: $(echo "$COMMIT_MSG" | head -1)"
          else what="\`${sha}\` (${EVENT})"; fi
          text=":white_check_mark: *__APP_NAME__ build ready*"$'\n'"${what}"
          [ -n "$PR_URL" ] && text+=$'\n'"Pull request: ${PR_URL}"
          text+=$'\n'"Download (sign in to GitHub, kept 14 days): ${URL}"
          d="EOF_$(openssl rand -hex 8)"
          { echo "text<<$d"; echo "$text"; echo "$d"; } >> "$GITHUB_OUTPUT"
          if [ -n "$JIRA_KEY" ]; then
            source .github/scripts/jira.sh
            jira_comment "$JIRA_KEY" "Test build is ready: [Download|${URL}] (GitHub sign-in needed, kept 14 days)."
          fi

      - name: "Slack: build ready"
        uses: slackapi/slack-github-action@v4.1.0
        continue-on-error: true
        with:
          method: chat.postMessage
          token: ${{ secrets.SLACK_BOT_TOKEN }}
          payload: |
            {"channel": ${{ toJSON(secrets.SLACK_USER_ID) }}, "text": ${{ toJSON(steps.msg.outputs.text) }}}

      - name: Report failure to Jira
        if: failure() && inputs.jira_key != ''
        run: |
          source .github/scripts/jira.sh
          jira_comment "$JIRA_KEY" "Build failed: [see the run|${RUN_URL}]"

      - name: "Slack: build failed"
        if: failure()
        uses: slackapi/slack-github-action@v4.1.0
        continue-on-error: true
        with:
          method: chat.postMessage
          token: ${{ secrets.SLACK_BOT_TOKEN }}
          payload: |
            {"channel": ${{ toJSON(secrets.SLACK_USER_ID) }}, "text": ${{ toJSON(format(':x: *__APP_NAME__ build failed* {0} · {1}', inputs.jira_key, env.RUN_URL)) }}}
```
