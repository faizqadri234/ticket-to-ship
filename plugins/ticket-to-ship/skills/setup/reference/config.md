# `.github/ticket-to-ship.yml`

The configuration every workflow reads at run time: Jira project and statuses, the check and test commands, protected and test paths, models per agent, size routing and flow limits. Fill it from what you learned about the repository. Ask the user before changing the model or flow defaults.

| Placeholder | Replace with |
|---|---|
| `__APP_NAME__` | The app or project name, e.g. `Acme Shop`. |
| `__JIRA_PROJECT__` | The Jira project key, e.g. `APP`. |
| `__ARTIFACT_PATH__` | The file the build step produces, e.g. `build/app-debug.apk` or `dist.zip`. |

Write everything inside the fence below to `.github/ticket-to-ship.yml`, exactly.

````yaml
# ticket-to-ship configuration. Read by every workflow at run time (with yq).
# Change values here instead of editing the workflows.

app_name: "__APP_NAME__"

jira:
  project: "__JIRA_PROJECT__"        # project key, e.g. APP
  label: "claude-fix"                # opt-in label on tickets
  statuses:                          # names on your board; a missing status is skipped
    refining: "Refining"
    needs_info: "Needs Info"
    ready: "Ready for Dev"
    in_progress: "In Progress"
    in_review: "In Review"

commands:
  check: "tools/ci_check.sh"         # Dev may run exactly this (lint + tests + compile)
  test: "tools/ci_check.sh"          # QA may run exactly this (can be the same script)

paths:
  # Extended regexes over repo-relative paths.
  protected: '^(\.github/|tools/ci_check\.sh|signing/|.*\.keystore$|.*\.jks$)'
  tests: '(^|/)(test|tests|__tests__|spec)/|(_test|\.test|\.spec)\.[A-Za-z]+$'

models:                              # aliases follow new model versions automatically
  ba: haiku
  qa: sonnet
  review: sonnet
  release: haiku
  pm: haiku
  dev:
    S: sonnet
    M: sonnet
    L: opus
    risk_high: opus
  escalate: opus                     # one retry when Dev's change fails the check

flow:
  mode: adlc                         # adlc = BA → Dev → QA → Review; dev-only = Dev only
  auto_approve: [S]                  # sizes that build right after the spec; [] = always wait for "Ready for Dev"
  max_questions: 2                   # BA question rounds before it must write a spec with assumptions
  max_rework: 1                      # automatic Dev rework rounds after a QA FAIL (0 or 1)
  qa_depth:
    S: light                         # light = run tests + check criteria by reading; full = write tests
    M: full
    L: full

build:
  enabled: true
  artifact: "__ARTIFACT_PATH__"      # file the build produces, e.g. build/app-debug.apk or dist.zip

notify:
  slack_channel: ""                  # empty = direct message to SLACK_USER_ID
````
