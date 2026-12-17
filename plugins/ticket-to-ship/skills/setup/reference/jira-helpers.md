# `.github/scripts/jira.sh`

Jira helpers that both workflows source. Write it to `.github/scripts/jira.sh` and make it executable. It needs no changes: the Jira site, email and token come from the repository's secrets at run time.

```bash
#!/usr/bin/env bash
# Jira helpers for the workflows. Source it:  source .github/scripts/jira.sh
# Uses env: JIRA_BASE_URL (your Jira site), JIRA_EMAIL, JIRA_API_TOKEN.
# Comments and moves are best-effort: an error prints a warning and never fails the job.

_jira_ready() {
  [[ "${1:-}" =~ ^[A-Z][A-Z0-9]+-[0-9]+$ ]] && [ -n "${JIRA_BASE_URL:-}" ] && [ -n "${JIRA_API_TOKEN:-}" ]
}

jira_get() {  # jira_get KEY "field,field"   -> issue JSON on stdout (fails on error)
  _jira_ready "$1" || { echo "::error::Jira is not configured or the key is invalid" >&2; return 1; }
  curl -fsS -u "$JIRA_EMAIL:$JIRA_API_TOKEN" "${JIRA_BASE_URL%/}/rest/api/2/issue/$1?fields=$2"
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
  local list id
  list=$(curl -fsS -u "$JIRA_EMAIL:$JIRA_API_TOKEN" "${JIRA_BASE_URL%/}/rest/api/2/issue/$1/transitions") || list='{"transitions":[]}'
  id=$(jq -r --arg n "$2" '[.transitions[] | select((.to.name | ascii_downcase) == ($n | ascii_downcase) or (.name | ascii_downcase) == ($n | ascii_downcase))][0].id // empty' <<<"$list")
  if [ -z "$id" ]; then echo "No '$2' transition for $1, leaving status as is"; return 0; fi
  curl -fsS -o /dev/null -u "$JIRA_EMAIL:$JIRA_API_TOKEN" -H "Content-Type: application/json" \
    -X POST --data "{\"transition\":{\"id\":\"$id\"}}" "${JIRA_BASE_URL%/}/rest/api/2/issue/$1/transitions" \
    || echo "::warning::Jira transition of $1 failed"
  return 0
}
```
