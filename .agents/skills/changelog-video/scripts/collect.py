#!/usr/bin/env python3
"""Collect one local day of work on GitHub and git into day.json and day.md.

    collect.py 2026-12-10 --out ~/Movies/aither-changelog/2026-12-10/work
    collect.py 2026-12-10 --repo aither-computer/aither --repo aither-computer/computers

Needs gh (logged in) and git. Stdlib only.
"""
import argparse, datetime as dt, json, os, re, subprocess, sys


def run(*cmd, check=True):
    r = subprocess.run(cmd, capture_output=True, text=True)
    if check and r.returncode != 0:
        sys.exit(f"{' '.join(cmd)}: {r.stderr.strip()}")
    return r.stdout


def gh_json(*args):
    out = run("gh", *args)
    return json.loads(out) if out.strip() else []


def window(day):
    """The local day as an ISO range for GitHub search, and for git. Each end
    is its own local midnight, so a day with a DST change keeps its 23 or 25
    hours."""
    d = dt.date.fromisoformat(day)
    start = dt.datetime.combine(d, dt.time.min).astimezone()
    end = dt.datetime.combine(d + dt.timedelta(days=1), dt.time.min).astimezone() - dt.timedelta(seconds=1)
    return start, end, f"{start.isoformat(timespec='seconds')}..{end.isoformat(timespec='seconds')}"


def new_laws(repo, number):
    diff = run("gh", "pr", "diff", str(number), "-R", repo)
    laws, path = [], None
    for line in diff.splitlines():
        if line.startswith("+++ b/"):
            path = line[6:]
        elif path and path.endswith("LAWS.bend") and re.match(r"^\+law \w", line):
            laws.append(f"{path.split('/')[0]}: {line[5:].rstrip(':')}")
    return laws


def prs(repo, rng):
    items = gh_json("pr", "list", "-R", repo, "--state", "merged", "--limit", "200",
                    "--search", f"merged:{rng}",
                    "--json", "number,title,body,author,mergedAt,additions,deletions,files,url,headRefName,closingIssuesReferences")
    out = []
    for p in sorted(items, key=lambda p: p["mergedAt"]):
        out.append({
            "number": p["number"], "title": p["title"], "url": p["url"], "mergedAt": p["mergedAt"],
            "branch": p["headRefName"], "author": (p.get("author") or {}).get("login"),
            "additions": p["additions"], "deletions": p["deletions"],
            "files": [{"path": f["path"], "additions": f["additions"], "deletions": f["deletions"]} for f in p["files"]],
            "closes": [i["number"] for i in p.get("closingIssuesReferences") or []],
            "new_laws": new_laws(repo, p["number"]),
            "body": p.get("body") or "",
        })
    return out


def issues(repo, rng, what):
    fields = "number,title,labels,milestone,url,state,stateReason,closedAt,createdAt,body"
    items = gh_json("issue", "list", "-R", repo, "--state", "all", "--limit", "1000",
                    "--search", f"{what}:{rng}", "--json", fields)
    return [{
        "number": i["number"], "title": i["title"], "url": i["url"], "state": i["state"],
        "reason": i.get("stateReason"), "labels": [l["name"] for l in i["labels"]],
        "milestone": (i.get("milestone") or {}).get("title"),
        "body": (i.get("body") or "")[:1500],
    } for i in items]


def runs(repo, start, end):
    utc = lambda t: t.astimezone(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    items = gh_json("run", "list", "-R", repo, "--limit", "300",
                    "--created", f"{utc(start)}..{utc(end)}",
                    "--json", "name,event,conclusion,headBranch,createdAt")
    summary = {}
    for r in items:
        key = r["name"]
        s = summary.setdefault(key, {"success": 0, "failure": 0, "other": 0})
        c = r.get("conclusion") or "other"
        s[c if c in s else "other"] += 1
    return summary


def commits(start, end):
    log = run("git", "log", "origin/main", "--first-parent", "--no-merges",
              f"--since={start.isoformat()}", f"--until={end.isoformat()}",
              "--format=%h%x09%s", check=False)
    merges = run("git", "log", "origin/main", "--first-parent",
                 f"--since={start.isoformat()}", f"--until={end.isoformat()}",
                 "--format=%h%x09%s", check=False)
    return [l.split("\t", 1) for l in (merges or log).splitlines() if "\t" in l]


def digest(day, repos):
    lines = [f"# Work of {day}", ""]
    for name, r in repos.items():
        lines += [f"## {name}", "", f"Merged PRs: {len(r['prs'])} · issues opened: {len(r['opened'])} · closed: {len(r['closed'])}", ""]
        for p in r["prs"]:
            lines.append(f"- PR #{p['number']} {p['title']} (+{p['additions']} −{p['deletions']}, {len(p['files'])} files)")
            for law in p["new_laws"]:
                lines.append(f"  - new law {law}")
        if r["closed"]:
            lines += ["", "Closed issues:"] + [f"- #{i['number']} {i['title']} ({i['reason']})" for i in r["closed"]]
        if r["opened"]:
            lines += ["", f"Opened issues ({len(r['opened'])}):"] + [f"- #{i['number']} {i['title']}" for i in r["opened"][:40]]
            if len(r["opened"]) > 40:
                lines.append(f"- … and {len(r['opened']) - 40} more")
        if r["ci"]:
            lines += ["", "CI runs:"] + [f"- {k}: {v}" for k, v in r["ci"].items()]
        lines.append("")
    return "\n".join(lines)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("day", help="YYYY-MM-DD, local time")
    ap.add_argument("--repo", action="append", help="owner/name; default: the repo of the current directory")
    ap.add_argument("--out", required=True)
    a = ap.parse_args()
    repos = a.repo or [run("gh", "repo", "view", "--json", "nameWithOwner", "-q", ".nameWithOwner").strip()]
    start, end, rng = window(a.day)
    run("git", "fetch", "-q", "origin")
    data = {"day": a.day, "range": rng, "repos": {}}
    for repo in repos:
        data["repos"][repo] = {
            "prs": prs(repo, rng),
            "opened": issues(repo, rng, "created"),
            "closed": issues(repo, rng, "closed"),
            "ci": runs(repo, start, end),
        }
    data["commits"] = commits(start, end)
    os.makedirs(os.path.expanduser(a.out), exist_ok=True)
    out = os.path.expanduser(a.out)
    json.dump(data, open(os.path.join(out, "day.json"), "w"), indent=1)
    open(os.path.join(out, "day.md"), "w").write(digest(a.day, data["repos"]))
    for repo, r in data["repos"].items():
        print(f"{repo}: {len(r['prs'])} PRs, {len(r['opened'])} opened, {len(r['closed'])} closed")
    print(os.path.join(out, "day.md"))


if __name__ == "__main__":
    main()
