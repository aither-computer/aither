#!/usr/bin/env python3
"""Render a changelog script (JSON) to an MP4 with System 1 slides and narration.

    render.py script.json --out ~/Movies/aither-changelog/2026-12-10.mp4
    render.py script.json --out x.mp4 --frames-only     # slides only, to look at them
    render.py script.json --out x.mp4 --only 3,7        # redo some scenes

Each scene becomes one slide (headless Chrome, 1920x1080) held for the length
of its narration (macOS say). Unchanged scenes are cached in the work folder.
Writes <out>.srt beside the video. Stdlib only; needs Chrome, say and ffmpeg.
"""
import argparse, concurrent.futures as cf, hashlib, html, json, os, re, shutil, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
TEMPLATE = open(os.path.join(HERE, "..", "assets", "slide.html")).read()
LEXICON = json.load(open(os.path.join(HERE, "..", "assets", "lexicon.json")))
CHROME = os.environ.get("CHROME", "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")
PAD = 0.8  # seconds of silence after each narration
FPS = 30


def inline(text):
    """Escape, then **bold** and `code`."""
    t = html.escape(str(text))
    t = re.sub(r"`([^`]+)`", r"<code>\1</code>", t)
    return re.sub(r"\*\*([^*]+)\*\*", r"<b>\1</b>", t)


def bullets(items):
    return '<ul class="bullets">' + "".join(f"<li>{inline(b)}</li>" for b in items) + "</ul>"


def heading(s):
    out = ""
    if s.get("kicker"):
        out += f'<div class="kicker">{inline(s["kicker"])}</div>'
    if s.get("heading"):
        out += f"<h2>{inline(s['heading'])}</h2>"
    if s.get("lead"):
        out += f'<p class="lead">{inline(s["lead"])}</p>'
    return out


def body(s, work):
    k = s["kind"]
    note = f'<div class="note">{inline(s["note"])}</div>' if s.get("note") else ""
    cap = f'<div class="caption">{inline(s["caption"])}</div>' if s.get("caption") else ""
    if k == "title":
        sub = f'<p class="lead">{inline(s["subtitle"])}</p>' if s.get("subtitle") else ""
        return f'<div class="center"><h1>{inline(s["title"])}</h1>{sub}</div>{note}'
    if k == "section":
        kick = f'<div class="kicker">{inline(s["part"])}</div>' if s.get("part") else ""
        sub = f'<p class="lead">{inline(s["subtitle"])}</p>' if s.get("subtitle") else ""
        return f"{kick}<h1>{inline(s['title'])}</h1>{sub}"
    if k == "bullets":
        return heading(s) + bullets(s["bullets"]) + note
    if k == "code":
        code = f'<pre class="code">{html.escape(s["code"].rstrip())}</pre>'
        if s.get("bullets"):
            return heading(s) + f'<div class="cols"><div>{bullets(s["bullets"])}</div>{code}</div>' + cap
        return heading(s) + code + cap
    if k == "table":
        num = set(s.get("numeric", []))
        cls = lambda i: ' class="num"' if i in num else ""
        head = "".join(f"<th{cls(i)}>{inline(c)}</th>" for i, c in enumerate(s["columns"]))
        rows = "".join("<tr>" + "".join(f"<td{cls(i)}>{inline(c)}</td>" for i, c in enumerate(r)) + "</tr>" for r in s["rows"])
        return heading(s) + f"<table><tr>{head}</tr>{rows}</table>" + cap + note
    if k == "stats":
        cells = "".join(f'<div class="stat"><div class="v">{inline(x["value"])}</div><div class="l">{inline(x["label"])}</div></div>' for x in s["stats"])
        return heading(s) + f'<div class="stats" style="--n:{min(len(s["stats"]), 4)}">{cells}</div>' + note
    if k == "image":
        src = os.path.expanduser(s["src"])
        if os.path.exists(src):
            dst = os.path.join(work, "img-" + hashlib.sha1(src.encode()).hexdigest()[:10] + os.path.splitext(src)[1])
            shutil.copyfile(src, dst)
            src = "file://" + dst
        return heading(s) + f'<div class="img"><img src="{html.escape(src)}"></div>' + cap
    sys.exit(f"unknown scene kind: {k}")


def spoken(text):
    for k, v in LEXICON.items():
        text = re.sub(k, v, text)
    return text


def sh(*cmd):
    r = subprocess.run(cmd, capture_output=True, text=True)
    if r.returncode != 0:
        sys.exit(f"{cmd[0]} failed: {r.stderr[-800:]}")
    return r.stdout


def duration(path):
    return float(sh("ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", path))


def scene_job(i, s, meta, work, voice, rate, frames_only):
    key = hashlib.sha1(json.dumps([s, meta["menu"][i], voice, rate, TEMPLATE, LEXICON], sort_keys=True).encode()).hexdigest()[:12]
    base = os.path.join(work, f"{i:03d}-{key}")
    page = TEMPLATE.replace("{{CLASS}}", s["kind"]).replace("{{MENU_LEFT}}", inline(meta["left"])) \
        .replace("{{MENU_RIGHT}}", inline(meta["menu"][i])).replace("{{TITLE}}", inline(s.get("window") or meta["title"])) \
        .replace("{{BODY}}", body(s, work))
    if not os.path.exists(base + ".png"):
        open(base + ".html", "w").write(page)
        sh(CHROME, "--headless=new", "--disable-gpu", "--hide-scrollbars", "--force-device-scale-factor=2",
           "--window-size=960,540", "--default-background-color=FFFFFFFF", f"--screenshot={base}.png", "file://" + base + ".html")
    if frames_only:
        return base, 0.0
    if not os.path.exists(base + ".aiff"):
        sh("say", "-v", voice, "-r", str(rate), "-o", base + ".aiff", spoken(s["narration"]))
    talk = duration(base + ".aiff")
    total = max(talk + PAD, float(s.get("min_seconds", 3)))
    if not os.path.exists(base + ".mp4"):
        sh("ffmpeg", "-y", "-v", "error", "-loop", "1", "-framerate", str(FPS), "-i", base + ".png", "-i", base + ".aiff",
           "-af", "apad", "-t", f"{total:.3f}", "-c:v", "libx264", "-tune", "stillimage", "-pix_fmt", "yuv420p",
           "-vf", "scale=1920:1080:flags=neighbor", "-r", str(FPS), "-c:a", "aac", "-b:a", "160k", "-ar", "48000",
           base + ".mp4")
    return base, talk


def srt_time(t):
    ms = int(round(t * 1000))
    return f"{ms // 3600000:02d}:{ms // 60000 % 60:02d}:{ms // 1000 % 60:02d},{ms % 1000:03d}"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("script")
    ap.add_argument("--out", required=True)
    ap.add_argument("--work", help="cache folder; default: <out without .mp4>-work")
    ap.add_argument("--voice", default=None)
    ap.add_argument("--rate", type=int, default=None)
    ap.add_argument("--only", help="comma list of scene indexes to redo")
    ap.add_argument("--frames-only", action="store_true")
    ap.add_argument("--jobs", type=int, default=4)
    a = ap.parse_args()
    doc = json.load(open(a.script))
    scenes = doc["scenes"]
    out = os.path.expanduser(a.out)
    work = os.path.expanduser(a.work or os.path.splitext(out)[0] + "-work")
    os.makedirs(work, exist_ok=True)
    voice, rate = a.voice or doc.get("voice", "Samantha"), a.rate or doc.get("rate", 180)
    if a.only:
        for i in map(int, a.only.split(",")):
            for f in os.listdir(work):
                if f.startswith(f"{i:03d}-"):
                    os.remove(os.path.join(work, f))
    part, menu = "", []
    for i, s in enumerate(scenes):
        if s["kind"] == "section":
            part = s.get("part") or s["title"]
        menu.append(f"{part + ' · ' if part else ''}{i + 1}/{len(scenes)}")
    meta = {"title": doc.get("title", "aither changelog"), "left": f"{doc.get('title', 'aither changelog')} · {doc['day']}", "menu": menu}
    with cf.ThreadPoolExecutor(a.jobs) as ex:
        results = list(ex.map(lambda i: scene_job(i, scenes[i], meta, work, voice, rate, a.frames_only), range(len(scenes))))
    if a.frames_only:
        for base, _ in results:
            print(base + ".png")
        return
    os.makedirs(os.path.dirname(out) or ".", exist_ok=True)
    lst = os.path.join(work, "concat.txt")
    open(lst, "w").write("".join(f"file '{b}.mp4'\n" for b, _ in results))
    sh("ffmpeg", "-y", "-v", "error", "-f", "concat", "-safe", "0", "-i", lst, "-c", "copy", "-movflags", "+faststart", out)
    # Subtitles: each scene's sentences share its narration time by length.
    t, n, cues = 0.0, 1, []
    for (base, talk), s in zip(results, scenes):
        seg = duration(base + ".mp4")
        sentences = [x for x in re.split(r"(?<=[.!?])\s+", s["narration"].strip()) if x]
        total = sum(len(x) for x in sentences) or 1
        u = t
        for x in sentences:
            d = talk * len(x) / total
            cues.append(f"{n}\n{srt_time(u)} --> {srt_time(u + d)}\n{x}\n")
            n, u = n + 1, u + d
        t += seg
    open(os.path.splitext(out)[0] + ".srt", "w").write("\n".join(cues))
    words = sum(len(s["narration"].split()) for s in scenes)
    print(f"{out}: {len(scenes)} scenes, {words} words, {t / 60:.1f} min")


if __name__ == "__main__":
    main()
