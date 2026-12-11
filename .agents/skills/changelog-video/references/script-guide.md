# Writing script.json

## Contents
- The file
- Scene kinds
- The shape of a 10 minute video
- Narration
- Slide limits
- Facts and safety

## The file

```json
{
  "day": "2026-12-10",
  "title": "aither changelog",
  "voice": "Samantha",
  "rate": 180,
  "scenes": [ { "kind": "title", "title": "…", "narration": "…" } ]
}
```

Each scene has `kind`, `narration` (the words that `say` speaks while the
slide shows), and optional `window` (the name in the title bar; default
`title`), `kicker`, `heading`, `lead`, `note`, `caption` and `min_seconds`.
Slide text takes `**bold**` and `` `code` ``. A `section` scene sets the
part name that the menu bar shows on the scenes after it.

## Scene kinds

| Kind | Fields | Use |
| --- | --- | --- |
| `title` | `title`, `subtitle`, `note` | The first scene |
| `section` | `part`, `title`, `subtitle` | An inverted card that starts a part |
| `bullets` | `heading`, `lead`, `bullets` (list), `note` | A summary, a problem, a list of changes |
| `code` | `heading`, `code` (text), `caption`, optional `bullets` (puts the code at the right) | A law, a def, a diff hunk, a command |
| `table` | `heading`, `columns`, `rows`, `numeric` (column indexes, right aligned), `caption` | Measurements, before and after |
| `stats` | `heading`, `stats` (list of `{value, label}`, 4 at most), `note` | The numbers of the day |
| `image` | `heading`, `src` (a local file or URL), `caption` | A screenshot of the site, the notebook or a chart |

## The shape of a 10 minute video

At `rate` 180, ten minutes holds about 1650 words, with 0.8 s of silence
after each scene. Use 35 to 45 scenes; keep each narration under 90 words
(30 s), so the picture changes often.

1. **Title** (one scene, 10 s): the date and the themes of the day.
2. **Part 1, the day in plain words** (2 to 3 min, 300 to 450 words).
   Group the work into 3 to 6 themes (not one scene for each PR). For each
   theme: what changed and why it matters for a user or for the roadmap.
   One `stats` scene with the numbers of the day (PRs merged, issues
   closed, laws added, tests). No jargon: say "a proof that training keeps
   the shape of the model", not "an invariant on Wts".
3. **Part 2, deep technical** (6 to 7 min, about 1100 words). For each
   theme, 4 to 8 scenes:
   - the problem and the constraint (`bullets`);
   - the design, with a real excerpt of the code or the diff (`code`);
   - the law and how the proof goes, in two or three steps (`code` with
     `bullets`);
   - the evidence: measurements, CI, review findings and their fixes
     (`table`, `bullets`);
   - what failed or surprised, and what it taught (from the session
     history, when it exists);
   - what stays open: the follow-up issues, with numbers.
4. **Part 3, next** (30 to 60 s): the open issues that come next, and the
   state of the current milestone (`gh issue list --milestone "<phase>"`).
5. **End** (a `title` scene): where to read more (the repository, the
   issue numbers).

A quiet day makes a shorter video. Do not pad: 4 minutes of real content is
better than 10 of filler. Say so in the report.

## Narration

- Spoken English: short sentences, one idea in each. No markdown, no
  lists, no parentheses.
- Do not read code aloud. Say what it does; the slide shows it.
- Say "pull request 398" or "issue 592". `#398` is read as "number 398"
  (`assets/lexicon.json`).
- Name a person or an app only for what they did ("CodeRabbit found…").
- Listen to a word that `say` may get wrong before the full render:
  `say -v Samantha "the RowTree of tensor"`. Fix it with an entry in
  `assets/lexicon.json` (a regular expression and its spoken form).

## Slide limits

The slide is 960 by 540 CSS pixels. Text past the window is cut.

- `bullets`: 6 items at most, about 70 characters each.
- `code`: 18 lines at most, about 90 characters each. Cut to the lines
  that matter; mark a cut with `…`.
- `table`: 8 rows at most, 5 columns at most.
- A `heading` fits on one line: about 45 characters.

## Facts and safety

- Each number and each claim comes from a source: a PR body, a README, an
  issue, a CI run, a measurement in the session history. Do not round in a
  way that changes the claim. When a number had caveats (a busy machine,
  one run), say so.
- The repository is public, so the video can be public. Leave out
  tokens, secrets, private host names and addresses, e-mail addresses and
  the contents of private chats.
