#!/usr/bin/env bash
# ticket-to-ship: store the pipeline's secrets in GitHub, checking each one first.
#
# Run it YOURSELF in a terminal (not through an AI assistant): it asks for tokens with hidden input,
# tests them against Jira / Slack / GitHub, and saves them with `gh secret set`. Nothing is written
# to disk or printed.
#
# Usage:  setup-secrets.sh [owner/repo]      (default: the repo of the current folder)
# Needs:  gh (logged in: `gh auth login`), curl, jq
set -uo pipefail

bold() { printf '\033[1m%s\033[0m\n' "$*"; }
ok()   { printf '  \033[32m✓\033[0m %s\n' "$*"; }
bad()  { printf '  \033[31m✗\033[0m %s\n' "$*"; }
die()  { bad "$*"; exit 1; }

for c in gh curl jq; do command -v "$c" >/dev/null || die "$c is not installed (macOS: brew install $c)"; done
gh auth status >/dev/null 2>&1 || die "gh is not logged in: run  gh auth login"

REPO="${1:-$(gh repo view --json nameWithOwner -q .nameWithOwner 2>/dev/null)}"
[ -n "$REPO" ] || die "Could not tell which repo: pass it, e.g.  setup-secrets.sh owner/repo"
gh repo view "$REPO" >/dev/null 2>&1 || die "No access to $REPO"
bold "Setting up ticket-to-ship secrets for $REPO"
EXISTING="$(gh secret list --repo "$REPO" --json name -q '.[].name' 2>/dev/null || true)"

ask() {  # ask VAR "prompt" hidden(0/1)
  local __v; if [ "$3" = 1 ]; then read -rsp "  $2: " __v; echo; else read -rp "  $2: " __v; fi
  __v="$(printf '%s' "$__v" | tr -d '[:space:]')"; printf -v "$1" '%s' "$__v"
}
keep() {  # keep NAME -> returns 0 when the secret exists and the user keeps it
  if grep -qx "$1" <<<"$EXISTING"; then
    local a; read -rp "  $1 is already set. Replace it? [y/N] " a
    [[ "$a" =~ ^[Yy] ]] || { ok "$1 kept"; return 0; }
  fi
  return 1
}
save() { printf '%s' "$2" | gh secret set "$1" --repo "$REPO" >/dev/null && ok "$1 saved" || bad "$1 could not be saved"; }

# ---- Claude ----
bold "1/4 Claude Code token"
if ! keep CLAUDE_CODE_OAUTH_TOKEN; then
  echo "  In another terminal run:  claude setup-token   and paste the token it prints."
  while :; do
    ask CLAUDE "CLAUDE_CODE_OAUTH_TOKEN (hidden)" 1
    [[ "$CLAUDE" == sk-ant-* ]] && break; bad "That does not look like a Claude token (it starts with sk-ant-). Try again."
  done
  save CLAUDE_CODE_OAUTH_TOKEN "$CLAUDE"; unset CLAUDE
fi

# ---- Jira ----
bold "2/4 Jira"
if keep JIRA_API_TOKEN; then :; else
  echo "  Create a token at https://id.atlassian.com/manage-profile/security/api-tokens"
  while :; do
    ask JURL "Jira site URL (e.g. https://yourteam.atlassian.net)" 0; JURL="${JURL%/}"
    ask JEMAIL "Your Atlassian login email" 0
    ask JTOKEN "JIRA_API_TOKEN (hidden)" 1
    who=$(curl -fsS -u "$JEMAIL:$JTOKEN" "$JURL/rest/api/2/myself" 2>/dev/null | jq -r '.displayName // empty')
    [ -n "$who" ] && { ok "Jira accepts it (signed in as $who)"; break; }
    bad "Jira rejected these details. Check the URL, email and token."
  done
  save JIRA_BASE_URL "$JURL"; save JIRA_EMAIL "$JEMAIL"; save JIRA_API_TOKEN "$JTOKEN"; unset JTOKEN
fi

# ---- Slack ----
bold "3/4 Slack"
STOKEN=""
if ! keep SLACK_BOT_TOKEN; then
  echo "  Create the app from the manifest (assets/slack-app-manifest.yml), install it, copy the xoxb- token."
  while :; do
    ask STOKEN "SLACK_BOT_TOKEN (hidden, xoxb-…)" 1
    r=$(curl -sS -H "Authorization: Bearer $STOKEN" https://slack.com/api/auth.test)
    [ "$(jq -r .ok <<<"$r")" = true ] && { ok "Slack accepts it (workspace: $(jq -r .team <<<"$r"))"; break; }
    bad "Slack rejected it: $(jq -r .error <<<"$r")"
  done
  save SLACK_BOT_TOKEN "$STOKEN"
fi
if ! keep SLACK_USER_ID; then
  echo "  Your member ID: Slack → your profile → ⋮ → Copy member ID"
  while :; do ask SUSER "SLACK_USER_ID (U…)" 0; [[ "$SUSER" =~ ^[UW][A-Z0-9]+$ ]] && break; bad "Member IDs look like U01ABCDE2FG"; done
  if [ -n "$STOKEN" ]; then
    r=$(curl -sS -H "Authorization: Bearer $STOKEN" -H "Content-Type: application/json; charset=utf-8" \
        --data "$(jq -n --arg c "$SUSER" '{channel:$c,text:":wave: ticket-to-ship is connected. You will get your ticket updates here."}')" \
        https://slack.com/api/chat.postMessage)
    [ "$(jq -r .ok <<<"$r")" = true ] && ok "Test DM sent: check Slack" || bad "Test DM failed: $(jq -r .error <<<"$r")"
  fi
  save SLACK_USER_ID "$SUSER"
fi
unset STOKEN

# ---- GitHub ----
bold "4/4 GitHub"
cur=$(gh api "repos/$REPO/actions/permissions/workflow" -q .can_approve_pull_request_reviews 2>/dev/null || echo "?")
if [ "$cur" = true ]; then ok "Actions may already open pull requests"
else
  read -rp "  Allow GitHub Actions to create pull requests in $REPO? (needed for the PR step) [Y/n] " a
  if [[ ! "$a" =~ ^[Nn] ]]; then
    perm=$(gh api "repos/$REPO/actions/permissions/workflow" -q .default_workflow_permissions 2>/dev/null || echo read)
    gh api -X PUT "repos/$REPO/actions/permissions/workflow" -f default_workflow_permissions="$perm" \
      -F can_approve_pull_request_reviews=true >/dev/null && ok "Turned on" || bad "Could not change it (are you an admin?)"
  fi
fi
echo "  The token Jira uses goes ONLY into the Jira rule's hidden header, not into GitHub."
echo "  Create it at https://github.com/settings/personal-access-tokens/new"
echo "    Repository access: only $REPO · Permissions: Contents → Read and write"
read -rp "  Test that token now? [y/N] " a
if [[ "$a" =~ ^[Yy] ]]; then
  ask PAT "Fine-grained token (hidden, not saved)" 1
  code=$(curl -s -o /dev/null -w '%{http_code}' -X POST -H "Authorization: Bearer $PAT" \
    -H "Accept: application/vnd.github+json" -H "X-GitHub-Api-Version: 2022-11-28" \
    "https://api.github.com/repos/$REPO/dispatches" -d '{"event_type":"ticket-to-ship-ping"}')
  unset PAT
  [ "$code" = 204 ] && ok "It can start workflows in $REPO. Paste it into the Jira rule's Authorization header." \
                    || bad "GitHub answered $code: check the repository access and Contents: Read and write"
fi

bold "Done. Secrets now in $REPO:"
gh secret list --repo "$REPO"
