# `.github/workflows/build.yml`

The check and test build. Called by `ticket.yml`, and also runs on pushes, pull requests and by hand. Fill in the toolchain and build steps for this stack.

| Placeholder | Replace with |
|---|---|
| `__DEFAULT_BRANCH__` | The default branch, e.g. `main`. |
| `# __TOOLCHAIN_SETUP__` | Steps that install the language toolchain (e.g. `actions/setup-node@v4` + `npm ci`). Same in every file that has it. |
| `# __BUILD_STEPS__` | Steps that make the test build, producing `build.artifact`. |

Write everything inside the fence below to `.github/workflows/build.yml`, exactly.

````yaml
name: build

# Runs the check and makes a test build. Called by ticket.yml for each pull request it opens,
# and also runs on its own for pushes to the default branch, pull requests and by hand.
on:
  push:
    branches: ["__DEFAULT_BRANCH__"]
    paths-ignore: ["**.md", "docs/**", ".github/**"]
  pull_request:
    paths-ignore: ["**.md", "docs/**"]
  workflow_dispatch:
  workflow_call:
    inputs:
      ref: { type: string, required: true }
      jira_key: { type: string, default: "" }
      notify: { type: boolean, default: true }
    outputs:
      artifact_url: { value: "${{ jobs.build.outputs.artifact_url }}" }

permissions:
  contents: read

jobs:
  build:
    runs-on: ubuntu-latest
    timeout-minutes: 45
    outputs:
      artifact_url: ${{ steps.upload.outputs.artifact-url }}
    env:
      KEY: ${{ inputs.jira_key || '' }}
      RUN_URL: ${{ github.server_url }}/${{ github.repository }}/actions/runs/${{ github.run_id }}
    steps:
      - uses: actions/checkout@v6
        with:
          ref: ${{ inputs.ref || github.sha }}
          persist-credentials: false

      # __TOOLCHAIN_SETUP__

      - name: Check
        run: |
          source .github/scripts/t2s.sh
          CHECK=$(cfg '.commands.check')
          safe_cmd_path "$CHECK" || { echo "::error::commands.check '$CHECK' is not an executable script"; exit 1; }
          "./${CHECK#./}"

      # __BUILD_STEPS__

      - name: Name the artifact
        id: name
        run: |
          source .github/scripts/t2s.sh
          app=$(cfg '.app_name' app | tr -c 'A-Za-z0-9._-' '-' | sed 's/-*$//')
          echo "name=${app}-${KEY:-build}-${GITHUB_RUN_NUMBER}" >> "$GITHUB_OUTPUT"
          echo "path=$(cfg '.build.artifact')" >> "$GITHUB_OUTPUT"

      - name: Upload the test build
        id: upload
        uses: actions/upload-artifact@v6
        with:
          name: ${{ steps.name.outputs.name }}
          path: ${{ steps.name.outputs.path }}
          if-no-files-found: error
          retention-days: 14

      - name: "Jira: test build ready"
        if: inputs.notify && env.KEY != ''
        env:
          JIRA_BASE_URL: ${{ secrets.JIRA_BASE_URL }}
          JIRA_EMAIL: ${{ secrets.JIRA_EMAIL }}
          JIRA_API_TOKEN: ${{ secrets.JIRA_API_TOKEN }}
          URL: ${{ steps.upload.outputs.artifact-url }}
        run: |
          source .github/scripts/jira.sh
          jira_comment "$KEY" "📦 Test build ready: [download|$URL] (kept 14 days)"

      - name: "Slack: build ready"
        if: inputs.notify && env.KEY != ''
        uses: ./.github/actions/slack
        with:
          token: ${{ secrets.SLACK_BOT_TOKEN }}
          user: ${{ secrets.SLACK_USER_ID }}
          text: ":package: Test build ready for *${{ env.KEY }}* · ${{ steps.upload.outputs.artifact-url }}"
````
