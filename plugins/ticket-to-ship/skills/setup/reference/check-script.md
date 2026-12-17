# `tools/ci_check.sh`

The check command: the one command Claude may run on the runner, and the gate before a pull request is opened. Write it to `tools/ci_check.sh` (or the path you chose), make it executable, and replace the three commented sections with real commands for this stack. Make it fast (under about 2 minutes), non-interactive, exiting non-zero on any failure.

| Placeholder | Replace with |
|---|---|
| `# __LINT__` | lint / static analysis, e.g. `npm run lint`, `flutter analyze`, `./gradlew lint`, `ruff check .` |
| `# __TESTS__` | unit tests, e.g. `npm test -- --ci`, `flutter test`, `pytest -q` |
| `# __COMPILE__` | a compile/build check, optional if build.yml builds anyway |

```bash
#!/usr/bin/env bash
# The ONE command Claude is allowed to run on the runner, and the gate before a PR is opened.
# Make it fast (under ~2 minutes), non-interactive, and fail loudly (non-zero exit) on any problem.
# Claude cannot edit this file (it is in the workflow's protected paths).
set -euo pipefail
cd "$(dirname "$0")/.."

echo "== Lint / static analysis"
# __LINT__        e.g. npm run lint | flutter analyze | ./gradlew lint | ruff check .

echo "== Unit tests"
# __TESTS__       e.g. npm test -- --ci | flutter test | ./gradlew testDebugUnitTest | pytest -q

echo "== Build compiles"
# __COMPILE__     e.g. npm run build | ./gradlew assembleDebug (optional if build.yml builds anyway)

echo "ALL CHECKS PASSED"
```
