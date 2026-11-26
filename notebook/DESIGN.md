# The look of the notebook

The notebook page has the look of the Macintosh System 1 (1984). The user
dashboards (`bi`, `console`) will use the same parts. The website at
aither.computer has its own design and does not use these parts.

The style is in `Page.style.p1` to `Page.style.p3` of `page.bend`.

## Rules

- Use one bit: black `#000` and white `#fff` only. Do not use gray, color,
  transparency or anti-aliased shading. A gray area is a pattern of dots.
- Use sharp corners. A push button is the only part with round corners
  (6 px).
- Make a shadow a hard line of 1 px, down and to the right.
- Show a press by inversion: black ground, white text.
- Show an error by inversion and a double border, as an alert box.
- Show a state that is not important with italic text, not with gray text.
- The page has no dark mode. The original had none.

## Patterns

| Token | Value | Use |
| --- | --- | --- |
| `--dots` | `repeating-conic-gradient(#000 0 25%, #fff 0 50%) 0 0 / 2px 2px` | The desk, the scroll bar tracks |
| `--lines` | `repeating-linear-gradient(#000 0 1px, #fff 1px 2px)` | The title bar of a window |

## Type

| Token | Fonts | Use |
| --- | --- | --- |
| `--chrome` | Chicago, ChicagoFLF, Geneva, then a sans serif | Menus, buttons, titles, headings |
| `--body` | Geneva, then a sans serif | Text |
| `--mono` | Monaco, then Courier New | Code and output |

The page uses the fonts that the computer of the user has. It does not
include a font. macOS has Geneva and Monaco. Other systems show the
fallback fonts. `-webkit-font-smoothing: none` keeps the edges sharp on
macOS. The sizes are 10, 12, 13, 14, 18 and 24 px.

## Parts

| Part | Class | Look |
| --- | --- | --- |
| Menu bar | `.menubar` | White, 20 px high, a black line below. The icon and the name at the left, the state at the right. An item inverts on hover. |
| Icon | `Page.icon` | Our own notebook of 16 by 16 dots, as SVG with `crispEdges`. |
| Desk | `body`, `.desk` | The `--dots` pattern. |
| Window | `.window` | White, a black border of 1 px, a shadow of 1 px. |
| Title bar | `.title` | 19 px high, the `--lines` pattern, the name in a white box at the center, a close box at the left. It stays at the top when the page scrolls. |
| Push button | `button` | White, a black border of 1 px, round corners of 6 px, bold `--chrome`. |
| Small button | `.ops button` | As a push button, with sharp corners. |
| Field | `.src` | White, a black border of 1 px. The border is 2 px when the field has the focus. |
| Output box | `.res` | A black border of 1 px, a header bar with the state and the time. |
| Alert box | `.res.fail` | A double border of 3 px, an inverted header bar. |
| Busy | `.busy` | The run button blinks between black and white. The pointer is the wait pointer. |
| Scroll bar | `::-webkit-scrollbar` | A track of `--dots`, a white thumb with a black border. |

## Not in the design

- Apple's fonts, icons or artwork. Make our own parts in the same spirit.
- Color. If a later part needs a second state, use a pattern or inversion.
