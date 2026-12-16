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
