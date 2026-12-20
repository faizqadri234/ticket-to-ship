# `.github/actions/slack/action.yml`

A small local action that sends one Slack message through Slack's official action, to the user's DM or the configured channel. Write it unchanged.

No placeholders.

Write everything inside the fence below to `.github/actions/slack/action.yml`, exactly.

````yaml
name: ticket-to-ship Slack message
description: Sends one Slack message (DM to the user, or the configured channel) through Slack's official action. Never fails the job.
inputs:
  text:
    description: Message text (Slack mrkdwn)
    required: true
  token:
    description: Slack bot token (pass secrets.SLACK_BOT_TOKEN)
    required: true
  user:
    description: Slack member ID for DMs (pass secrets.SLACK_USER_ID)
    required: true
runs:
  using: composite
  steps:
    - name: Pick the destination
      id: dest
      shell: bash
      env:
        USER_ID: ${{ inputs.user }}
      run: |
        ch=$(yq -r '.notify.slack_channel // ""' .github/ticket-to-ship.yml 2>/dev/null || true)
        [ "$ch" = "null" ] && ch=""
        echo "channel=${ch:-$USER_ID}" >> "$GITHUB_OUTPUT"
    - name: Send
      if: inputs.token != '' && steps.dest.outputs.channel != ''
      uses: slackapi/slack-github-action@v4.1.0
      continue-on-error: true
      with:
        method: chat.postMessage
        token: ${{ inputs.token }}
        payload: |
          {"channel": ${{ toJSON(steps.dest.outputs.channel) }}, "text": ${{ toJSON(inputs.text) }}, "unfurl_links": false}
````
