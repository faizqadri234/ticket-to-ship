---
name: status
description: Show the ticket-to-ship board for the current repository - which tickets need a person, which agent and model is running right now, what's waiting, failed or done this week. Use when the user asks for the pipeline status, the dashboard, what the agents are doing, or what needs their attention.
argument-hint: "[refresh] [html]"
---

# ticket-to-ship status

Show the board. Only read; never change tickets, runs or pull requests. Never print or handle
secret values. Use `gh` (it must be installed and logged in; if not, say so and stop).

The board data lives in the repository's pinned issue *ticket-to-ship board*, which the
`board.yml` workflow keeps up to date. It holds the Markdown board and, inside an HTML comment
starting `<!-- t2s-board-data`, the same data as JSON.

## Steps
1. **Refresh, if asked** (`$ARGUMENTS` contains `refresh`, or the board is older than about 30
   minutes and something is running): `gh workflow run board.yml`, wait about 20 seconds, then
   check `gh run list --workflow board.yml -L 1` until it has finished.
2. **Read the board**: find the issue with
   `gh issue list --label ticket-to-ship-board --state open --limit 1 --json number,url`, save
   its body (`gh issue view <n> --json body -q .body > "$TMPDIR/t2s-board.md"`), and extract the
   data with `python3 .github/scripts/board.py extract "$TMPDIR/t2s-board.md"`. No issue yet:
   suggest `gh workflow run board.yml` (it creates the issue) and stop.
3. **Add what's live right now**:
   `gh run list --workflow ticket.yml --status in_progress --json databaseId,displayTitle,url`.
   For each, `gh run view <id> --json jobs -q '.jobs[] | select(.status=="in_progress") | .name'`.
   The run title is `<KEY> · <stage>`, and each agent job's name includes its model, e.g.
   `Dev (sonnet)`. Use these to correct the "Running now" section if the board is behind.
4. **Show it** in the conversation, most important first:
   - one summary line (counts);
   - **Needs you**: each ticket, what to do, and the link;
   - **Running now**: ticket, stage, agent and model, and how long it has been running;
   - **Failed**: ticket and run link;
   - **Waiting** and **Done this week**, short.

   End with the board issue's link and when it was last updated.
5. **HTML view** (if `$ARGUMENTS` contains `html`, or the user asks for a visual page): write the
   corrected JSON to `$TMPDIR/t2s-board.json`, run
   `python3 .github/scripts/board.py html "$TMPDIR/t2s-board.json" > "$TMPDIR/t2s-board.html"`
   and open it (`open` on macOS, `xdg-open` on Linux, `start` on Windows). The page stays on
   this computer.

If `.github/scripts/board.py` or `board.yml` is missing, the repository has an older install:
suggest re-running `/ticket-to-ship:setup` to add the dashboard.
