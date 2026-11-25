# The proofs of the laws in LAWS.bend. Run: bend PROOF.bend

import Base
import ./notebook.bend as N
import ./program.bend as P
import ./LAWS.bend as Laws

# The file format
# ---------------

# A quoted line, when unquoted, does not change. mark: the line starts
# with "%".
law unquote_put:
  for mark: Bool
  for h: Char
  for t: String
  {N.Text.unquote(N.Text.quote.put(mark, h, t)) == SCon{h, t} : String}

def unquote_put(mark, h, t):
  match mark:
    case False{}:
      {==}
    case True{}:
      {==}

# A line that is wrapped, then unwrapped, does not change.
law unwrap_wrap:
  for mode: N.Mode
  for s: String
  {N.Line.unwrap(mode, N.Line.wrap(mode, s)) == s : String}

def unwrap_wrap(mode, s):
  match mode s:
    case N.Code{} _:
      {==}
    case N.Text{} SNil{}:
      {==}
    case N.Text{} SCon{+h, t}:
      unquote_put(Char.is_eq(h, '%'), h, t)

def wrap_all(+mode: N.Mode, xs: List<&2, String>) -> List<&2, String>:
  match xs:
    case Nil{}:
      Nil{}
    case h <> t:
      N.Line.wrap(mode, h) <> wrap_all(mode, t)

law unwrap_all_wrap:
  for +mode: N.Mode
  for +xs: List<&2, String>
  {N.Line.unwrap_all(mode, wrap_all(mode, xs)) == xs : List<&2, String>}

def unwrap_all_wrap(mode, xs):
  match xs:
    case Nil{}:
      {==}
    case h <> t:
      %unwrap_all_wrap(mode, t) : {N.Line.unwrap(mode, N.Line.wrap(mode, h)) <> N.Line.unwrap_all(mode, wrap_all(mode, t)) == h <> _ : List<&2, String>}
      %unwrap_wrap(mode, h) : {N.Line.unwrap(mode, N.Line.wrap(mode, h)) <> N.Line.unwrap_all(mode, wrap_all(mode, t)) == _ <> N.Line.unwrap_all(mode, wrap_all(mode, t)) : List<&2, String>}
      {==}

# The lines of a cell body, when split, give back the wrapped lines.
law split_body:
  for +mode: N.Mode
  for +src: List<&2, String>
  for +rest: List<&2, N.Line>
  for +cells: List<&2, N.Cell>
  for e: {(Nil{}, cells) == N.Notebook.split(rest) : List<&2, String> & List<&2, N.Cell>}
  {(wrap_all(mode, src), cells) == N.Notebook.split(N.Cell.body(mode, src, rest)) : List<&2, String> & List<&2, N.Cell>}

def split_body(mode, src, rest, cells, e):
  match src:
    case Nil{}:
      e
    case h <> t:
      %split_body(mode, t, rest, cells, e) : {(N.Line.wrap(mode, h) <> wrap_all(mode, t), cells) == N.Notebook.split.put(N.Body{N.Line.wrap(mode, h)}, _) : List<&2, String> & List<&2, N.Cell>}
      {==}

# The lines of a notebook, when split, have no lines before the first mark.
law split_encode:
  for +cells: List<&2, N.Cell>
  {(Nil{}, cells) == N.Notebook.split(N.Notebook.encode(cells)) : List<&2, String> & List<&2, N.Cell>}

def split_encode(cells):
  match cells:
    case Nil{}:
      {==}
    case N.Cell{mode, src} <> t:
      %split_body(mode, src, N.Notebook.encode(t), t, split_encode(t)) : {(Nil{}, N.Cell{mode, src} <> t) == N.Notebook.split.put(N.Mark{mode}, _) : List<&2, String> & List<&2, N.Cell>}
      %unwrap_all_wrap(mode, src) : {(Nil{}, N.Cell{mode, _} <> t) == N.Notebook.split.put(N.Mark{mode}, (wrap_all(mode, src), t)) : List<&2, String> & List<&2, N.Cell>}
      {==}

def Laws.round_trip(cells):
  %split_encode(cells) : {N.Notebook.lead(_) == cells : List<&2, N.Cell>}
  {==}

# The line map
# ------------

def Laws.same_lines(tag, last, src):
  match src:
    case Nil{}:
      {==}
    case h <> t:
      %Laws.same_lines(tag, last, t) : {1n+List.length(&2, String, P.Prog.lines(tag, last, t)) == 1n+_ : Nat}
      {==}

def Laws.find_here(cell, size, rest, n, e):
  %Equal.sym(Bool, Nat.is_lt(n, size), True{}, e) : {P.Prog.find.put(_, cell, n, P.Prog.find(rest, Nat.sub(n, size))) == Some{P.Spot{cell, 1n+n}} : Maybe<&2, P.Spot>}
  {==}

# size + n is not less than size.
law lt_add:
  for size: Nat
  for n: Nat
  {False{} == Nat.is_lt(Nat.add(size, n), size) : Bool}

def lt_add(size, n):
  match size n:
    case 0n 0n:
      {==}
    case 0n 1n+np:
      {==}
    case 1n+p _:
      lt_add(p, n)

# size + n, less size, is n.
law sub_add:
  for size: Nat
  for n: Nat
  {Nat.sub(Nat.add(size, n), size) == n : Nat}

def sub_add(size, n):
  match size n:
    case 0n 0n:
      {==}
    case 0n 1n+np:
      {==}
    case 1n+p _:
      sub_add(p, n)

def Laws.find_skip(cell, size, rest, n):
  %sub_add(size, n) : {P.Prog.find.put(Nat.is_lt(Nat.add(size, n), size), cell, Nat.add(size, n), P.Prog.find(rest, Nat.sub(Nat.add(size, n), size))) == P.Prog.find(rest, _) : Maybe<&2, P.Spot>}
  %lt_add(size, n) : {P.Prog.find.put(_, cell, Nat.add(size, n), P.Prog.find(rest, Nat.sub(Nat.add(size, n), size))) == P.Prog.find(rest, Nat.sub(Nat.add(size, n), size)) : Maybe<&2, P.Spot>}
  {==}
