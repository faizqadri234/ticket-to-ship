# `.github/scripts/jira.sh`

Jira helpers. Write it unchanged and make it executable. The Jira site, email and token come from the repository secrets at run time.

No placeholders.

Write everything inside the fence below to `.github/scripts/jira.sh`, exactly.

````bash
#!/usr/bin/env bash
# Jira helpers for the workflows. Source it:  source .github/scripts/jira.sh
# Uses env: JIRA_BASE_URL (your Jira site), JIRA_EMAIL, JIRA_API_TOKEN.
# Every comment the pipeline writes starts with the marker below, so runs can tell the
# pipeline's own comments from people's. Writes are best-effort: errors warn, never fail a job.

T2S_MARK="[ticket-to-ship]"

_jira_ready() {
  [[ "${1:-}" =~ ^[A-Z][A-Z0-9]+-[0-9]+$ ]] && [ -n "${JIRA_BASE_URL:-}" ] && [ -n "${JIRA_API_TOKEN:-}" ]
}

_jira() {  # _jira METHOD PATH [json-body]  -> response body on stdout
  local url="${JIRA_BASE_URL%/}/rest/api/$2"
  if [ -n "${3:-}" ]; then
    curl -fsS -u "$JIRA_EMAIL:$JIRA_API_TOKEN" -H "Content-Type: application/json" -X "$1" --data "$3" "$url"
  else
    curl -fsS -u "$JIRA_EMAIL:$JIRA_API_TOKEN" -X "$1" "$url"
  fi
}

jira_get() {  # jira_get KEY "field,field"  -> issue JSON (fails on error)
  _jira_ready "$1" || { echo "::error::Jira is not configured or the key is invalid" >&2; return 1; }
  _jira GET "2/issue/$1?fields=$2"
}

jira_comment() {  # jira_comment KEY "text (Jira wiki markup)"
  _jira_ready "$1" || return 0
  _jira POST "2/issue/$1/comment" "$(jq -n --arg b "$T2S_MARK $2" '{body: $b}')" >/dev/null \
    || echo "::warning::Jira comment on $1 failed"
  return 0
}

jira_move() {  # jira_move KEY "Status name"  (only if that transition exists; empty name = skip)
  _jira_ready "$1" || return 0
  [ -n "${2:-}" ] || return 0
  local list id
  list=$(_jira GET "2/issue/$1/transitions") || list='{"transitions":[]}'
  id=$(jq -r --arg n "$2" '[.transitions[] | select((.to.name | ascii_downcase) == ($n | ascii_downcase) or (.name | ascii_downcase) == ($n | ascii_downcase))][0].id // empty' <<<"$list")
  if [ -z "$id" ]; then echo "No '$2' transition for $1, leaving status as is"; return 0; fi
  _jira POST "2/issue/$1/transitions" "{\"transition\":{\"id\":\"$id\"}}" >/dev/null \
    || echo "::warning::Jira transition of $1 failed"
  return 0
}

jira_label() {  # jira_label KEY add|remove LABEL
  _jira_ready "$1" || return 0
  _jira PUT "2/issue/$1" "$(jq -n --arg op "$2" --arg l "$3" '{update: {labels: [{($op): $l}]}}')" >/dev/null \
    || echo "::warning::Jira label $2 '$3' on $1 failed"
  return 0
}

jira_search() {  # jira_search "JQL" "field,field" [max]  -> {"issues":[...]} (fails on error)
  local q; q=$(jq -rn --arg j "$1" '$j|@uri')
  _jira GET "3/search/jql?jql=${q}&fields=$2&maxResults=${3:-100}"
}

md_to_jira() {  # Markdown headings and bold -> Jira wiki markup (stdin -> stdout)
  sed -E 's/^### (.*)/h4. \1/; s/^## (.*)/h3. \1/; s/^# (.*)/h2. \1/; s/\*\*([^*]+)\*\*/*\1*/g'
}

jira_to_md() {  # the reverse, for specs people may have edited in Jira (stdin -> stdout)
  sed -E 's/^h4\. (.*)/### \1/; s/^h3\. (.*)/## \1/; s/^h2\. (.*)/# \1/'
}
````
