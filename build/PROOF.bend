import Base
import ./edges.bend as E
import ./LAWS.bend as Laws

law put_nonempty:
  for seen: Bool
  for line: String
  for h: String
  for t: E.Names()
  {List.is_empty(&2, String, E.put(seen, line, h <> t)) == False{} : Bool}

def put_nonempty(seen, line, h, t):
  match seen:
    case True{}:
      {==}
    case False{}:
      {==}

law emit_empty:
  for +ok: Bool
  for +line: String
  for +rest: E.Names()
  {List.is_empty(&2, String, E.emit(ok, line, rest)) == Bool.and(ok, List.is_empty(&2, String, rest)) : Bool}

def emit_empty(ok, line, rest):
  match ok:
    case True{}:
      {==}
    case False{}:
      match rest:
        case Nil{}:
          {==}
        case +h <> +t:
          put_nonempty(E.has(h <> t, line), line, h, t)

def Laws.clean_iff_valid(edges):
  match edges:
    case Nil{}:
      {==}
    case +h <> +t:
      %Laws.clean_iff_valid(t) : {List.is_empty(&2, String, E.report(h <> t)) == Bool.and(E.valid(h), _) : Bool}
      emit_empty(E.valid(h), E.diagnostic(h), E.report(t))

law put_unique:
  for +seen: Bool
  for +line: String
  for +rest: E.Names()
  for e: {seen == E.has(rest, line) : Bool}
  for ih: {E.unique(rest) == True{} : Bool}
  {E.unique(E.put(seen, line, rest)) == True{} : Bool}

def put_unique(seen, line, rest, e, ih):
  match seen:
    case True{}:
      ih
    case False{}:
      %e : {Bool.and(Bool.not(_), E.unique(rest)) == True{} : Bool}
      ih

law emit_unique:
  for ok: Bool
  for +line: String
  for +rest: E.Names()
  for ih: {E.unique(rest) == True{} : Bool}
  {E.unique(E.emit(ok, line, rest)) == True{} : Bool}

def emit_unique(ok, line, rest, ih):
  match ok:
    case True{}:
      ih
    case False{}:
      put_unique(E.has(rest, line), line, rest, {==}, ih)

def Laws.no_duplicates(edges):
  match edges:
    case Nil{}:
      {==}
    case +h <> +t:
      emit_unique(E.valid(h), E.diagnostic(h), E.report(t), Laws.no_duplicates(t))

# Compare identical diagnostics all the way down to the bits. The
# checker cannot evaluate a comparison on a variable by reduction.
law bool_self:
  for +b: Bool
  {Bool.cmp(b, b) == EQ{} : Cmp}

def bool_self(b):
  match b:
    case False{}:
      {==}
    case True{}:
      {==}

law word_self:
  for +n: Nat
  for +w: Word(n)
  {Word.cmp(n, w, w) == EQ{} : Cmp}

def word_self(n, w):
  match n:
    case 0n:
      {==}
    case 1n+p:
      match w:
        case WCon{+bit, +t}:
          %Equal.sym(Cmp, Word.cmp(p, t, t), EQ{}, word_self(p, t)) : {Word.cmp.fin(bit, bit, _) == EQ{} : Cmp}
          bool_self(bit)

law u32_self:
  for +x: U32
  {U32.cmp(x, x) == EQ{} : Cmp}

def u32_self(x):
  match x:
    case U32{+w}:
      word_self(32n, w)

law char_self:
  for +c: Char
  {Char.cmp(c, c) == ((c, c), EQ{}) : (Char & Char) & Cmp}

def char_self(c):
  match c:
    case Chr{+x}:
      %Equal.sym(Cmp, U32.cmp(x, x), EQ{}, u32_self(x)) : {((Chr{x}, Chr{x}), _) == ((Chr{x}, Chr{x}), EQ{}) : (Char & Char) & Cmp}
      {==}

law string_self:
  for +s: String
  {String.cmp(s, s) == ((s, s), EQ{}) : (String & String) & Cmp}

def string_self(s):
  match s:
    case SNil{}:
      {==}
    case SCon{+h, +t}:
      %Equal.sym((Char & Char) & Cmp, Char.cmp(h, h), ((h, h), EQ{}), char_self(h)) : {String.cmp.fin(t, t, _) == ((SCon{h, t}, SCon{h, t}), EQ{}) : (String & String) & Cmp}
      %Equal.sym((String & String) & Cmp, String.cmp(t, t), ((t, t), EQ{}), string_self(t)) : {String.cmp.rec(h, h, _) == ((SCon{h, t}, SCon{h, t}), EQ{}) : (String & String) & Cmp}
      {==}

law eq_self:
  for +s: String
  {String.eq(s, s) == True{} : Bool}

def eq_self(s):
  %Equal.sym((String & String) & Cmp, String.cmp(s, s), ((s, s), EQ{}), string_self(s)) : {Cmp.is_eq(Pair.snd(String & String, Cmp, _)) == True{} : Bool}
  {==}

law put_here:
  for +seen: Bool
  for +line: String
  for +rest: E.Names()
  for e: {seen == E.has(rest, line) : Bool}
  {E.has(E.put(seen, line, rest), line) == True{} : Bool}

def put_here(seen, line, rest, e):
  match seen:
    case True{}:
      Equal.sym(Bool, True{}, E.has(rest, line), e)
    case False{}:
      %Equal.sym(Bool, String.eq(line, line), True{}, eq_self(line)) : {Bool.or(_, E.has(rest, line)) == True{} : Bool}
      {==}

law or_true:
  for x: Bool
  {Bool.or(x, True{}) == True{} : Bool}

def or_true(x):
  match x:
    case False{}:
      {==}
    case True{}:
      {==}

law put_keeps:
  for seen: Bool
  for +line: String
  for +rest: E.Names()
  for +key: String
  for ih: {E.has(rest, key) == True{} : Bool}
  {E.has(E.put(seen, line, rest), key) == True{} : Bool}

def put_keeps(seen, line, rest, key, ih):
  match seen:
    case True{}:
      ih
    case False{}:
      %Equal.sym(Bool, E.has(rest, key), True{}, ih) : {Bool.or(String.eq(line, key), _) == True{} : Bool}
      or_true(String.eq(line, key))

law emit_keeps:
  for ok: Bool
  for +line: String
  for +rest: E.Names()
  for +key: String
  for ih: {E.has(rest, key) == True{} : Bool}
  {E.has(E.emit(ok, line, rest), key) == True{} : Bool}

def emit_keeps(ok, line, rest, key, ih):
  match ok:
    case True{}:
      ih
    case False{}:
      put_keeps(E.has(rest, line), line, rest, key, ih)

def Laws.bad_edge_reported(before, edge, after, bad):
  match before:
    case Nil{}:
      %Equal.sym(Bool, E.valid(edge), False{}, bad) : {E.has(E.emit(_, E.diagnostic(edge), E.report(after)), E.diagnostic(edge)) == True{} : Bool}
      put_here(E.has(E.report(after), E.diagnostic(edge)), E.diagnostic(edge), E.report(after), {==})
    case +h <> +t:
      emit_keeps(E.valid(h), E.diagnostic(h),
        E.report(List.append(&2, E.Edge, t, edge <> after)), E.diagnostic(edge),
        Laws.bad_edge_reported(t, edge, after, bad))
