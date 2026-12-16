#!/usr/bin/env bash
# Helpers for the workflows: a Slack direct message to the owner and Jira comments/status moves.
# Source it:  source .github/scripts/notify.sh
# Uses env: SLACK_BOT_TOKEN, SLACK_USER_ID, JIRA_BASE_URL, JIRA_EMAIL, JIRA_API_TOKEN.
# Every helper is best-effort: a missing secret or an API error prints a warning and never fails the job.

slack_dm() {  # slack_dm "message text (Slack mrkdwn)"
  if [ -z "${SLACK_BOT_TOKEN:-}" ] || [ -z "${SLACK_USER_ID:-}" ]; then
    echo "::warning::Slack secrets not set, skipping DM"; return 0
  fi
  local body resp
  body=$(jq -n --arg ch "$SLACK_USER_ID" --arg t "$1" '{channel: $ch, text: $t, unfurl_links: false}')
  resp=$(curl -sS -X POST https://slack.com/api/chat.postMessage \
    -H "Authorization: Bearer $SLACK_BOT_TOKEN" -H "Content-Type: application/json; charset=utf-8" \
    --data "$body") || { echo "::warning::Slack request failed"; return 0; }
  if [ "$(echo "$resp" | jq -r .ok)" != "true" ]; then
    echo "::warning::Slack DM failed: $(echo "$resp" | jq -r .error)"
  fi
  return 0
}

_jira_ready() {
  [[ "${1:-}" =~ ^[A-Z][A-Z0-9]+-[0-9]+$ ]] && [ -n "${JIRA_BASE_URL:-}" ] && [ -n "${JIRA_API_TOKEN:-}" ]
}

jira_comment() {  # jira_comment KEY "text (Jira wiki markup)"
  _jira_ready "$1" || return 0
  local body
  body=$(jq -n --arg b "$2" '{body: $b}')
  curl -fsS -o /dev/null -u "$JIRA_EMAIL:$JIRA_API_TOKEN" -H "Content-Type: application/json" \
    -X POST --data "$body" "${JIRA_BASE_URL%/}/rest/api/2/issue/$1/comment" \
    || echo "::warning::Jira comment on $1 failed"
  return 0
}

jira_move() {  # jira_move KEY "Status name"   (moves only if that transition exists)
  _jira_ready "$1" || return 0
  local id
  id=$(curl -fsS -u "$JIRA_EMAIL:$JIRA_API_TOKEN" "${JIRA_BASE_URL%/}/rest/api/2/issue/$1/transitions" |
    jq -r --arg n "$2" '[.transitions[] | select((.to.name | ascii_downcase) == ($n | ascii_downcase) or (.name | ascii_downcase) == ($n | ascii_downcase))][0].id // empty') || id=""
  if [ -z "$id" ]; then echo "No '$2' transition for $1, leaving status as is"; return 0; fi
  curl -fsS -o /dev/null -u "$JIRA_EMAIL:$JIRA_API_TOKEN" -H "Content-Type: application/json" \
    -X POST --data "{\"transition\":{\"id\":\"$id\"}}" "${JIRA_BASE_URL%/}/rest/api/2/issue/$1/transitions" \
    || echo "::warning::Jira transition of $1 failed"
  return 0
}
