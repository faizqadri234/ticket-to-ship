# `.github/scripts/t2s.sh`

Shared helpers: config reading, model routing, patch hand-off between jobs, and the protected-path and test-only guards. Write it unchanged and make it executable.

No placeholders.

Write everything inside the fence below to `.github/scripts/t2s.sh`, exactly.

````bash
#!/usr/bin/env bash
# ticket-to-ship helpers shared by the workflows. Source it:  source .github/scripts/t2s.sh
# Needs: yq and jq (both preinstalled on GitHub's Ubuntu runners).

T2S_CONFIG=".github/ticket-to-ship.yml"

cfg() {  # cfg '.path.to.value' [default]
  local v
  v=$(yq -r "$1 // \"\"" "$T2S_CONFIG" 2>/dev/null) || v=""
  [ "$v" = "null" ] && v=""
  printf '%s' "${v:-${2:-}}"
}

model_ok() { [[ "${1:-}" =~ ^(haiku|sonnet|opus|fable|claude-[a-z0-9.-]+)$ ]]; }

cfg_model() {  # cfg_model '.models.ba' fallback
  local m; m=$(cfg "$1")
  if model_ok "$m"; then printf '%s' "$m"; else printf '%s' "$2"; fi
}

safe_cmd_path() {  # an executable script inside the repo, plain path characters only
  [[ "${1:-}" =~ ^\.?/?[A-Za-z0-9_][A-Za-z0-9_./-]*$ ]] && [[ "$1" != *..* ]] && [ -f "$1" ] && [ -x "$1" ]
}

set_out() {  # set_out name value   (multi-line safe)
  local d="EOF_$(openssl rand -hex 8)"
  { echo "$1<<$d"; printf '%s\n' "$2"; echo "$d"; } >> "$GITHUB_OUTPUT"
}

line_value() {  # line_value KEY file  -> value of the first line "KEY: value"
  grep -m1 -E "^$1:[[:space:]]*" "$2" 2>/dev/null | sed -E "s/^$1:[[:space:]]*//" | tr -d '\r'
}

claude_token() {  # tokens copied from a terminal can pick up line breaks or spaces
  CLAUDE_CODE_OAUTH_TOKEN="$(printf '%s' "${CLAUDE_CODE_OAUTH_TOKEN:-}" | tr -d '[:space:]')"
  export CLAUDE_CODE_OAUTH_TOKEN
}

claude_result() {  # claude_result run.json out.md  -> writes the result text; fails if the run errored
  jq -r '.result // ""' "$1" > "$2" 2>/dev/null || : > "$2"
  jq '{is_error, num_turns, duration_ms, total_cost_usd}' "$1" 2>/dev/null || true
  # Explicit check: jq's `//` treats false as missing, so `.is_error // true` would be wrong.
  [ "$(jq -r 'if .is_error == false then "ok" else "error" end' "$1" 2>/dev/null)" = "ok" ]
}

changed_files() {  # files changed in the work tree vs HEAD, including new files
  git add -A >/dev/null 2>&1
  git diff --cached --name-only
}

guard_protected() {  # fail if any changed file matches the protected regex
  local re; re=$(cfg '.paths.protected' '^\.github/')
  local bad; bad=$(changed_files | grep -E "$re" || true)
  if [ -n "$bad" ]; then echo "::error::Changed protected files:"; echo "$bad"; return 1; fi
}

guard_tests_only() {  # fail if any changed file is NOT a test file
  local re; re=$(cfg '.paths.tests' '(^|/)tests?/')
  local bad; bad=$(changed_files | grep -vE "$re" || true)
  if [ -n "$bad" ]; then echo "::error::QA may change test files only, but changed:"; echo "$bad"; return 1; fi
}

make_patch() {  # make_patch out.patch  -> binary-safe patch of all changes vs HEAD
  git add -A >/dev/null 2>&1
  git diff --cached --binary > "$1"
}

apply_patches() {  # apply_patches dir name1 name2 ...  (applies dir/name.patch in order, committing each)
  local dir="$1"; shift
  git config user.name "ticket-to-ship"; git config user.email "ticket-to-ship@users.noreply.github.com"
  for n in "$@"; do
    [ -n "$n" ] || continue
    local p="$dir/$n.patch"
    [ -s "$p" ] || { echo "No changes in $n"; continue; }
    git apply --index --binary "$p" && git commit -q -m "t2s: $n" || { echo "::error::Could not apply $n"; return 1; }
  done
}

stage_inputs() {  # copy the ticket and the spec (approved spec, or the BA's spec from this run) into .t2s/
  cp .t2s/in/ticket.md .t2s/ticket.md
  if [ -s .t2s/in/spec.md ]; then cp .t2s/in/spec.md .t2s/spec.md
  elif [ -s .t2s/in/ba-spec.md ]; then cp .t2s/in/ba-spec.md .t2s/spec.md; fi
  return 0
}

route_model() {  # route_model SIZE RISK "labels"  -> model for the Dev agent (label override > risk > size)
  local size="${1:-M}" risk="${2:-low}" labels=" ${3//,/ } " m="" l
  [[ "$size" =~ ^[SML]$ ]] || size=M
  for l in opus sonnet haiku fable; do
    case "$labels" in *" model-$l "*) m="$l"; break ;; esac
  done
  if [ -z "$m" ] && [ "$risk" = "high" ]; then m=$(cfg '.models.dev.risk_high'); fi
  [ -n "$m" ] || m=$(cfg ".models.dev.$size")
  model_ok "$m" || m=$(cfg '.models.dev.M')
  model_ok "$m" || m=sonnet
  printf '%s' "$m"
}

qa_depth() {  # qa_depth SIZE -> light|full
  local d; d=$(cfg ".flow.qa_depth.${1:-M}" full)
  [[ "$d" =~ ^(light|full)$ ]] || d=full
  printf '%s' "$d"
}

auto_approved() {  # auto_approved SIZE -> exit 0 if this size builds without the "Ready for Dev" gate
  yq -r '.flow.auto_approve[]?' "$T2S_CONFIG" 2>/dev/null | grep -qx "${1:-none}"
}
````
