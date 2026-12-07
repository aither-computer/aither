# The board: the line picture behind the first screen of the site.
#
# The picture shows parts of a circuit board: chips, bundles of traces with
# 45 degree corners, and grids of letters. Each position is a whole number
# in a view of 1600 by 1000. The look comes from the style sheet of the
# page (page.bend): this file gives only the shapes.

import Base

# Shapes
# ------

def Svg.pt(x: U32, y: U32) -> String:
  U32.show(x) ++ "," ++ U32.show(y) ++ " "

def Svg.line(points: String) -> String:
  "<polyline points=\"" ++ points ++ "\"/>"

def Svg.dash(points: String) -> String:
  "<polyline class=\"dash\" points=\"" ++ points ++ "\"/>"

def Svg.via(x: U32, y: U32) -> String:
  "<circle class=\"via\" cx=\"" ++ U32.show(x) ++ "\" cy=\"" ++ U32.show(y) ++
  "\" r=\"4\"/>"

def Svg.rect(class: String, x: U32, y: U32, w: U32, h: U32) -> String:
  "<rect class=\"" ++ class ++ "\" x=\"" ++ U32.show(x) ++ "\" y=\"" ++
  U32.show(y) ++ "\" width=\"" ++ U32.show(w) ++ "\" height=\"" ++
  U32.show(h) ++ "\" rx=\"4\"/>"

def Svg.text(x: U32, y: U32, s: String) -> String:
  "<text x=\"" ++ U32.show(x) ++ "\" y=\"" ++ U32.show(y) ++ "\">" ++ s ++
  "</text>"

def Svg.shape(class: String, points: String) -> String:
  "<polygon class=\"" ++ class ++ "\" points=\"" ++ points ++ "\"/>"

# Traces
# ------

# One trace: horizontal from (x0, y) to a 45 degree corner of size c, then
# vertical at tx to y1. east: the trace goes to the right. south: it goes
# down after the corner.
def Bundle.one(east: Bool, south: Bool, +x0: U32, +y: U32, +tx: U32,
  +y1: U32, +c: U32) -> String:
  +hx = Bool.pick(U32, east, (tx - c : U32), (tx + c : U32))
  +cy = Bool.pick(U32, south, (y + c : U32), (y - c : U32))
  Svg.line(Svg.pt(x0, y) ++ Svg.pt(hx, y) ++ Svg.pt(tx, cy) ++ Svg.pt(tx, y1)) ++
  Svg.via(x0, y) ++ Svg.via(tx, y1)

# k traces that start at (x0, y0), g apart, and turn near x1 to end at y1.
# The traces are nested: they do not cross. i: the number of this trace.
# n: the count of all traces of the bundle.
def Bundle.hv(k: Nat, +i: U32, +n: U32, +east: Bool, +south: Bool, +x0: U32,
  +y0: U32, +x1: U32, +y1: U32, +g: U32, +c: U32) -> String:
  match k:
    case 0n:
      ""
    case 1n+p:
      +off = Bool.pick(U32, south, (i * g : U32),
        (((n - i : U32) - 1 : U32) * g : U32))
      +tx = Bool.pick(U32, east, (x1 - off : U32), (x1 + off : U32))
      Bundle.one(east, south, x0, (y0 + (i * g : U32) : U32), tx, y1, c) ++
      Bundle.hv(p, (i + 1 : U32), n, east, south, x0, y0, x1, y1, g, c)

# k straight horizontal traces from x0 to x1, g apart.
def Bus.h(k: Nat, +x0: U32, +x1: U32, +y: U32, +g: U32) -> String:
  match k:
    case 0n:
      ""
    case 1n+p:
      Svg.line(Svg.pt(x0, y) ++ Svg.pt(x1, y)) ++ Svg.via(x0, y) ++
      Svg.via(x1, y) ++ Bus.h(p, x0, x1, (y + g : U32), g)

# k straight vertical traces from y0 to y1, g apart.
def Bus.v(k: Nat, +x: U32, +y0: U32, +y1: U32, +g: U32) -> String:
  match k:
    case 0n:
      ""
    case 1n+p:
      Svg.line(Svg.pt(x, y0) ++ Svg.pt(x, y1)) ++ Svg.via(x, y0) ++
      Svg.via(x, y1) ++ Bus.v(p, (x + g : U32), y0, y1, g)

# k rows of letters. The rows use the texts a and b in turn.
def Rows.text(k: Nat, +x: U32, +y: U32, +dy: U32, +a: String, +b: String) ->
  String:
  match k:
    case 0n:
      ""
    case 1n+p:
      Svg.text(x, y, a) ++ Rows.text(p, x, (y + dy : U32), dy, b, a)

# The parts of the board
# ----------------------

def Art.defs() -> String:
  "<defs><pattern id=\"hatch\" width=\"10\" height=\"10\" patternUnits=\"userSpaceOnUse\" patternTransform=\"rotate(45)\"><line x1=\"0\" y1=\"0\" x2=\"0\" y2=\"10\"/></pattern><pattern id=\"dots\" width=\"12\" height=\"12\" patternUnits=\"userSpaceOnUse\"><rect x=\"3\" y=\"3\" width=\"5\" height=\"5\"/></pattern></defs>"

# The long chip at the top, with a window and a bar.
def Art.dip() -> String:
  Svg.rect("part", 810, 84, 380, 112) ++
  Svg.rect("part", 838, 126, 220, 40) ++
  Svg.rect("bar", 978, 136, 70, 20) ++
  Svg.text(826, 110, "AITHERAITHERAITHERAITH") ++
  Svg.text(826, 188, "BENDBENDBENDBENDBENDBE") ++
  Bundle.hv(4n, 0, 4, True{}, False{}, 800, 250, 900, 196, 14, 18) ++
  Bundle.hv(4n, 0, 4, False{}, False{}, 1060, 250, 960, 196, 14, 18) ++
  Svg.rect("hatch", 1212, 96, 60, 88) ++
  Svg.rect("part", 1212, 96, 60, 88)

# The frame of traces along the top, and the grid of dots.
def Art.top() -> String:
  Bundle.hv(3n, 0, 3, True{}, True{}, 0, 28, 1548, 150, 12, 16) ++
  Svg.rect("dots", 1296, 78, 156, 120) ++
  Svg.rect("part", 1296, 78, 156, 120) ++
  Bus.v(3n, 40, 250, 640, 14)

# The selector with letters at the right.
def Art.mux() -> String:
  Svg.shape("hatch", "1380,214 1460,250 1460,330 1380,366") ++
  Svg.shape("part", "1380,214 1460,250 1460,330 1380,366") ++
  Bus.h(4n, 1090, 1380, 248, 28) ++
  Svg.text(1482, 262, "LAWS") ++
  Svg.text(1482, 290, "PROOF") ++
  Svg.text(1482, 318, "BEND")

def Cpu.cells(k: Nat, +i: U32, +x: U32, +y: U32) -> String:
  match k:
    case 0n:
      ""
    case 1n+p:
      +cx = (x + ((i % 4 : U32) * 56 : U32) : U32)
      +cy = (y + ((i / 4 : U32) * 56 : U32) : U32)
      Svg.rect("cell", cx, cy, 44, 44) ++
      Svg.rect("core", (cx + 10 : U32), (cy + 10 : U32), 24, 24) ++
      Cpu.cells(p, (i + 1 : U32), x, y)

# The processor at the lower right, with a bundle of traces on each side.
def Art.cpu() -> String:
  Svg.rect("part", 1100, 560, 260, 260) ++
  Svg.rect("part", 1118, 578, 224, 224) ++
  Cpu.cells(16n, 0, 1124, 584) ++
  Bundle.hv(6n, 0, 6, True{}, True{}, 880, 400, 1220, 560, 16, 20) ++
  Bundle.hv(5n, 0, 5, False{}, True{}, 1600, 430, 1250, 560, 16, 20) ++
  Bundle.hv(6n, 0, 6, True{}, False{}, 0, 900, 1220, 820, 16, 20) ++
  Bundle.hv(5n, 0, 5, False{}, False{}, 1600, 900, 1250, 820, 16, 20) ++
  Bus.h(8n, 960, 1100, 634, 16) ++
  Bus.h(8n, 1360, 1600, 634, 16)

# The memory beside the processor: a chip that holds rows of letters.
def Art.memory() -> String:
  Svg.rect("part", 810, 614, 150, 152) ++
  Rows.text(6n, 824, 640, 22, "LAWSLAWS", "PROOFPRO")

# The small display with a wave.
def Art.wave() -> String:
  Svg.rect("part", 810, 792, 216, 84) ++
  Svg.line("830,834 842,834 848,818 856,850 864,812 872,856 880,824 888,844 896,830 904,838 912,834 934,834 940,822 948,846 956,816 964,852 972,828 980,840 988,834 1006,834")

# The whole picture.
def Art.board() -> String:
  "<svg class=\"board\" viewBox=\"0 0 1600 1000\" preserveAspectRatio=\"xMaxYMid slice\" aria-hidden=\"true\">" ++
  Art.defs() ++ Art.top() ++ Art.dip() ++ Art.mux() ++ Art.cpu() ++
  Art.memory() ++ Art.wave() ++ "</svg>"

# The mark of the site: a chip with the letter a.
def Art.mark() -> String:
  "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 64 64\"><rect width=\"64\" height=\"64\" rx=\"12\" fill=\"#109d52\"/><g stroke=\"#8fe0b0\" stroke-width=\"3\" stroke-linecap=\"round\"><path d=\"M20 6v8M32 6v8M44 6v8M20 50v8M32 50v8M44 50v8M6 20h8M6 32h8M6 44h8M50 20h8M50 32h8M50 44h8\"/></g><rect x=\"14\" y=\"14\" width=\"36\" height=\"36\" rx=\"6\" fill=\"#109d52\" stroke=\"#ffffff\" stroke-width=\"3\"/><text x=\"32\" y=\"42\" text-anchor=\"middle\" font-family=\"Helvetica Neue,Helvetica,Arial,sans-serif\" font-weight=\"800\" font-size=\"28\" fill=\"#ffffff\">a</text></svg>"
