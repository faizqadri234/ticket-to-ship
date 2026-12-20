# `.github/scripts/board.py`

The board builder for the dashboard (standard library only, no AI). Write it unchanged and make it executable.

No placeholders.

Write everything inside the fence below to `.github/scripts/board.py`, exactly.

````python
#!/usr/bin/env python3
"""ticket-to-ship board: turns Jira tickets, ticket.yml runs and claude/* pull requests into one
board (JSON), and renders it as Markdown (for the board issue) or a self-contained HTML page.
Standard library only. No AI, no network: the inputs are files fetched by the workflow or by gh.

  board.py build --issues issues.json --runs runs.json --jobs jobs.json --prs prs.json \
                 --label claude-fix --refining Refining --repo-url URL [--jira-url URL] > board.json
  board.py md board.json      > body.md
  board.py html board.json    > board.html
  board.py extract body.md    > board.json      (the JSON embedded in the board issue)
"""
import argparse, datetime as dt, html, json, re, sys

ACTIVE = {"queued", "in_progress", "waiting", "pending", "requested"}
SECTIONS = [
    ("needs_you", "🙋 Needs you"),
    ("running", "⚙️ Running now"),
    ("waiting", "📋 Waiting"),
    ("failed", "❌ Failed"),
    ("done", "✅ Done this week"),
]
MARK = "t2s-board-data"


def now():
    return dt.datetime.now(dt.timezone.utc)


def parse_time(s):
    if not s:
        return None
    s = s.strip().replace("Z", "+00:00")
    s = re.sub(r"\.\d+", "", s)
    s = re.sub(r"([+-]\d{2})(\d{2})$", r"\1:\2", s)
    try:
        return dt.datetime.fromisoformat(s)
    except ValueError:
        return None


def ago(s):
    t = parse_time(s)
    if not t:
        return ""
    m = int((now() - t).total_seconds() // 60)
    if m < 1:
        return "just now"
    if m < 60:
        return f"{m} min ago"
    if m < 48 * 60:
        return f"{m // 60} h ago"
    return f"{m // 1440} days ago"


def load(path, default):
    try:
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return default


def build(a):
    issues = load(a.issues, {}).get("issues", [])
    runs = load(a.runs, [])
    if isinstance(runs, dict):
        runs = runs.get("workflow_runs", [])
    jobs = load(a.jobs, {})
    prs = load(a.prs, [])
    week_ago = now() - dt.timedelta(days=7)

    tickets = {}

    def t(key):
        return tickets.setdefault(key, {"key": key, "title": "", "status": "", "category": "",
                                        "labels": [], "updated": "", "run": None, "pr": None})

    for i in issues:
        f = i.get("fields", {})
        x = t(i["key"])
        x.update(title=f.get("summary") or "", status=(f.get("status") or {}).get("name", ""),
                 category=((f.get("status") or {}).get("statusCategory") or {}).get("key", ""),
                 labels=f.get("labels") or [], updated=f.get("updated") or "")
        if a.jira_url:
            x["url"] = a.jira_url.rstrip("/") + "/browse/" + i["key"]

    # Latest run per ticket (runs arrive newest first; keep the first one seen).
    for r in runs:
        m = re.match(r"^([A-Z][A-Z0-9]+-\d+) · (\w+)", r.get("display_title") or "")
        if not m:
            continue
        x = t(m.group(1))
        if x["run"]:
            continue
        rid = str(r.get("id"))
        active_jobs = [j["name"].split(" / ")[0] for j in jobs.get(rid, [])
                       if j.get("status") in ("in_progress", "queued")]
        x["run"] = {"id": r.get("id"), "stage": m.group(2), "status": r.get("status"),
                    "conclusion": r.get("conclusion"), "url": r.get("html_url"),
                    "started": r.get("run_started_at") or r.get("created_at"),
                    "updated": r.get("updated_at"), "active_jobs": active_jobs}

    for p in prs:
        m = re.match(r"^claude/([A-Z][A-Z0-9]+-\d+)$", p.get("headRefName") or "")
        if not m:
            continue
        x = t(m.group(1))
        state = p.get("state", "").upper()
        cur = x["pr"]
        if cur and cur["state"] == "OPEN" and state != "OPEN":
            continue
        x["pr"] = {"number": p.get("number"), "url": p.get("url"), "state": state,
                   "draft": bool(p.get("isDraft")), "merged": p.get("mergedAt"),
                   "updated": p.get("updatedAt")}
        if not x["title"]:
            x["title"] = re.sub(r"^[A-Z][A-Z0-9]+-\d+:\s*", "", p.get("title") or "")

    board = {k: [] for k, _ in SECTIONS}
    for x in tickets.values():
        run, pr, labels = x["run"], x["pr"], x["labels"]
        running = bool(run and run["status"] in ACTIVE)
        sized = any(l.startswith("size-") for l in labels)
        if running:
            x["note"] = ", ".join(run["active_jobs"]) or f"{run['stage']} stage starting"
            board["running"].append(x)
        elif "needs-info" in labels:
            x["note"] = "Answer the BA's question in Jira"
            board["needs_you"].append(x)
        elif x["status"] and a.refining and x["status"].lower() == a.refining.lower() and sized:
            x["note"] = "Review the spec, then move the ticket to Ready for Dev"
            board["needs_you"].append(x)
        elif pr and pr["state"] == "OPEN" and pr["draft"]:
            x["note"] = "QA failed: look at the pull request and decide"
            board["needs_you"].append(x)
        elif pr and pr["state"] == "OPEN":
            x["note"] = "Test the build and merge the pull request"
            board["needs_you"].append(x)
        elif run and run["conclusion"] == "failure":
            x["note"] = "The run failed: open it to see why"
            board["failed"].append(x)
        elif x["category"] == "done" or (pr and pr["merged"]):
            when = parse_time((pr or {}).get("merged") or x["updated"])
            if when and when >= week_ago:
                x["note"] = "Merged" if pr and pr["merged"] else x["status"]
                board["done"].append(x)
        elif x["key"] and (x["status"] or run):
            x["note"] = x["status"] or "No run yet"
            board["waiting"].append(x)

    for k in board:
        board[k].sort(key=lambda x: (x.get("run") or {}).get("updated") or x["updated"] or "", reverse=True)
    return {"generated": now().strftime("%Y-%m-%dT%H:%M:%SZ"), "repo_url": a.repo_url,
            "label": a.label, "counts": {k: len(v) for k, v in board.items()}, "board": board}


def links_md(x):
    out = []
    if x.get("pr"):
        out.append(f"[PR #{x['pr']['number']}]({x['pr']['url']})")
    if x.get("run") and x["run"].get("url"):
        out.append(f"[run]({x['run']['url']})")
    return " · ".join(out)


def esc_md(s):
    return (s or "").replace("|", "\\|").replace("\n", " ").strip()


def md(b):
    c = b["counts"]
    lines = ["# 🚢 ticket-to-ship board", "",
             f"**{c['needs_you']}** need you · **{c['running']}** running · **{c['waiting']}** waiting · "
             f"**{c['failed']}** failed · **{c['done']}** done this week", ""]
    for k, title in SECTIONS:
        items = b["board"][k]
        lines.append(f"## {title} ({len(items)})")
        if not items:
            lines += ["_Nothing here._", ""]
            continue
        lines += ["| Ticket | Title | What | Links | Updated |", "|---|---|---|---|---|"]
        for x in items:
            key = f"[{x['key']}]({x['url']})" if x.get("url") else x["key"]
            upd = ago((x.get("run") or {}).get("updated") or (x.get("pr") or {}).get("updated") or x["updated"])
            lines.append(f"| {key} | {esc_md(x['title'])[:90]} | {esc_md(x.get('note'))} | {links_md(x)} | {upd} |")
        lines.append("")
    lines += [f"_Updated {b['generated'].replace('T', ' ').replace('Z', ' UTC')} by the board workflow. "
              f"Run it again from the Actions tab, or use `/ticket-to-ship:status` in Claude Code._", "",
              f"<!-- {MARK}", json.dumps(b, ensure_ascii=False).replace("--", "\\u002d\\u002d"), "-->"]
    out = "\n".join(lines) + "\n"
    if len(out) > 60000:  # GitHub issue bodies are limited to 65536 characters
        out = "\n".join(lines[:-3])[:60000] + "\n\n_The board is too long to show in full._\n"
    return out


def page(b):
    e = html.escape
    cards = []
    for k, title in SECTIONS:
        items = b["board"][k]
        rows = []
        for x in items:
            key = f'<a href="{e(x["url"])}">{e(x["key"])}</a>' if x.get("url") else e(x["key"])
            links = []
            if x.get("pr"):
                links.append(f'<a href="{e(x["pr"]["url"])}">PR #{x["pr"]["number"]}</a>')
            if x.get("run") and x["run"].get("url"):
                links.append(f'<a href="{e(x["run"]["url"])}">run</a>')
            upd = ago((x.get("run") or {}).get("updated") or (x.get("pr") or {}).get("updated") or x["updated"])
            rows.append(f'<li><div class="top"><span class="key">{key}</span><span class="when">{e(upd)}</span></div>'
                        f'<div class="title">{e(x["title"])}</div><div class="note">{e(x.get("note") or "")}</div>'
                        f'<div class="links">{" · ".join(links)}</div></li>')
        body = "".join(rows) or '<li class="empty">Nothing here</li>'
        cards.append(f'<section class="{k}"><h2>{e(title)} <span>{len(items)}</span></h2><ul>{body}</ul></section>')
    c = b["counts"]
    return f"""<!doctype html><html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1"><title>ticket-to-ship board</title>
<style>
:root{{--bg:#f6f7f9;--card:#fff;--ink:#16181d;--mute:#667085;--line:#e4e7ec;--accent:#d97706}}
@media (prefers-color-scheme:dark){{:root{{--bg:#0f1115;--card:#171a21;--ink:#e8eaf0;--mute:#98a2b3;--line:#262b36}}}}
*{{box-sizing:border-box}}body{{margin:0;font:15px/1.45 system-ui,-apple-system,Segoe UI,sans-serif;background:var(--bg);color:var(--ink)}}
header{{padding:28px 32px 8px}}h1{{margin:0;font-size:22px}}.sum{{color:var(--mute);margin-top:6px}}
main{{display:grid;grid-template-columns:repeat(auto-fit,minmax(260px,1fr));gap:16px;padding:16px 32px 32px}}
section{{background:var(--card);border:1px solid var(--line);border-radius:12px;padding:14px}}
section.needs_you{{border-top:3px solid var(--accent)}}section.running{{border-top:3px solid #2563eb}}
section.failed{{border-top:3px solid #dc2626}}section.done{{border-top:3px solid #16a34a}}section.waiting{{border-top:3px solid #98a2b3}}
h2{{font-size:14px;margin:0 0 10px;display:flex;justify-content:space-between}}h2 span{{color:var(--mute)}}
ul{{list-style:none;margin:0;padding:0;display:grid;gap:10px}}li{{border:1px solid var(--line);border-radius:8px;padding:10px}}
li.empty{{color:var(--mute);border-style:dashed;text-align:center}}.top{{display:flex;justify-content:space-between}}
.key{{font-weight:600}}.when,.links{{color:var(--mute);font-size:13px}}.note{{margin:4px 0;font-size:14px}}
a{{color:inherit}}footer{{color:var(--mute);font-size:13px;padding:0 32px 24px}}
</style></head><body>
<header><h1>🚢 ticket-to-ship board</h1><div class="sum">{c['needs_you']} need you · {c['running']} running ·
{c['waiting']} waiting · {c['failed']} failed · {c['done']} done this week</div></header>
<main>{''.join(cards)}</main>
<footer>Generated {e(b['generated'])} · <a href="{e(b.get('repo_url') or '#')}">repository</a></footer>
</body></html>
"""


def extract(text):
    m = re.search(r"<!-- " + MARK + r"\n(.*?)\n-->", text, re.S)
    if not m:
        sys.exit("No board data found")
    return json.loads(m.group(1))


def main():
    ap = argparse.ArgumentParser()
    sub = ap.add_subparsers(dest="cmd", required=True)
    b = sub.add_parser("build")
    for n in ("issues", "runs", "jobs", "prs"):
        b.add_argument("--" + n, required=True)
    b.add_argument("--label", default="claude-fix")
    b.add_argument("--refining", default="Refining")
    b.add_argument("--repo-url", default="")
    b.add_argument("--jira-url", default="")
    for n in ("md", "html", "extract"):
        sub.add_parser(n).add_argument("file")
    a = ap.parse_args()
    if a.cmd == "build":
        json.dump(build(a), sys.stdout, ensure_ascii=False, indent=1)
    elif a.cmd == "extract":
        json.dump(extract(open(a.file, encoding="utf-8").read()), sys.stdout, ensure_ascii=False, indent=1)
    else:
        data = load(a.file, None)
        if data is None:
            sys.exit("Cannot read board JSON")
        sys.stdout.write(md(data) if a.cmd == "md" else page(data))


if __name__ == "__main__":
    main()
````
