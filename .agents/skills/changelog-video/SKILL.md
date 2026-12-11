---
name: changelog-video
description: Make a narrated changelog video (about 10 minutes, MP4 with subtitles) of one day of work on the aither project, in the Macintosh System 1 look of the notebook. A plain-words review of the day comes first, then a deep technical part with code, laws, measurements and review findings. Use when asked for a changelog video, a daily video, a video recap or summary of the work of a day, or a video that explains what was done on a date.
---

# Changelog video

The video goes to `~/Movies/aither-changelog/<day>.mp4`, with
`<day>.srt` beside it. Work files go to `~/Movies/aither-changelog/<day>-work/`.
Never commit a video or its work files.

Needs `gh` (logged in), `git`, `ffmpeg`, macOS `say` and Google Chrome.
Paths below are relative to this skill's folder.

## Workflow

1. **Pick the day.** Default: today, local time. "Yesterday" is the day
   before. Set `D=YYYY-MM-DD` and `W=~/Movies/aither-changelog/$D-work`.

2. **Collect the facts.** Run from the aither repository:

   ```bash
   scripts/collect.py "$D" --repo aither-computer/aither --repo aither-computer/computers --out "$W"
   ```

   It writes `$W/day.json` and the digest `$W/day.md`: merged PRs (with
   diff stats and the laws they add), issues opened and closed, CI runs,
   commits on `main`. Many issues opened or closed in one batch (an import,
   a cleanup) are one item, not many.

3. **Read deeper.** For each merged PR: its body, the review threads
   (`gh api repos/<repo>/pulls/<n>/comments`), the key hunks of
   `gh pr diff <n>`, and the README sections with numbers. For each closed
   issue: its closing comment. When the harness has session history (in
   omp: `session://`; in Claude Code: the project transcripts), skim the
   sessions of the day for what was tried, what failed and why. That is
   the best material of Part 2.

4. **Write `$W/script.json`.** Read `references/script-guide.md` first: the
   scene kinds, the shape of the 10 minutes, narration rules, slide limits,
   and the rule that each number has a source.

5. **Look at the slides** before the narration:

   ```bash
   scripts/render.py "$W/script.json" --out ~/Movies/aither-changelog/$D.mp4 --frames-only
   ffmpeg -v error -y -pattern_type glob -i "$W/*.png" -vf "scale=480:-1,tile=4x4" "$W/sheet-%d.png"
   ```

   Read the sheets. Fix text that is cut or crowded, then render again;
   only changed scenes are made again.

6. **Render the video:**

   ```bash
   scripts/render.py "$W/script.json" --out ~/Movies/aither-changelog/$D.mp4
   ```

   It prints the count of scenes and words and the length. Aim for 9 to 11
   minutes on a full day. To redo some scenes: `--only 4,9`. Voice and
   speed: `"voice"` and `"rate"` in the script, or `--voice`, `--rate`.

7. **Check and report.** Listen to the first and one middle scene
   (`afplay "$W"/000-*.aiff`). Report the path of the video, its length,
   and the themes it covers.
