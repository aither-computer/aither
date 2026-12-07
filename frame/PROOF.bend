# The proofs of the laws in LAWS.bend. Run: bend frame/PROOF.bend

import Base
import ./csv.bend as C
import ./frame.bend as F
import ./LAWS.bend as Laws

# CSV
# ---
#
# The parser finds the class of each character again. A proof cannot
# split on a computed class. Thus the lemmas take a class k and the proof
# e that k is the class of the character h, and they split on k.

# The token of h, when its class is k.
law tok:
  for +h: Char
  for +x: String
  for +k: C.Class
  for e: {k == C.Class.of(h) : C.Class}
  {C.Tok{k, h} <> C.Csv.tokens(x) == C.Csv.tokens(SCon{h, x}) : List<&2, C.Tok>}

def tok(h, x, k, e):
  %e : {C.Tok{k, h} <> C.Csv.tokens(x) == C.Tok{_, h} <> C.Csv.tokens(x) : List<&2, C.Tok>}
  {==}

# In a quoted field, one escaped character gives that character.
law quoted_put:
  for +k: C.Class
  for +h: Char
  for +x: String
  for +e: {k == C.Class.of(h) : C.Class}
  {C.Csv.parse(C.Csv.tokens(C.Csv.esc.put(k, h, x)), C.Quoted{}) == C.Rows.push(h, C.Csv.parse(C.Csv.tokens(x), C.Quoted{})) : C.Rows()}

def quoted_put(k, h, x, e):
  match k:
    case C.Quote{}:
      %tok(h, SCon{h, x}, C.Quote{}, e) : {C.Csv.parse(_, C.Quoted{}) == C.Rows.push(h, C.Csv.parse(C.Csv.tokens(x), C.Quoted{})) : C.Rows()}
      %tok(h, x, C.Quote{}, e) : {C.Csv.parse(_, C.After{}) == C.Rows.push(h, C.Csv.parse(C.Csv.tokens(x), C.Quoted{})) : C.Rows()}
      {==}
    case C.Comma{}:
      %tok(h, x, C.Comma{}, e) : {C.Csv.parse(_, C.Quoted{}) == C.Rows.push(h, C.Csv.parse(C.Csv.tokens(x), C.Quoted{})) : C.Rows()}
      {==}
    case C.Line{}:
      %tok(h, x, C.Line{}, e) : {C.Csv.parse(_, C.Quoted{}) == C.Rows.push(h, C.Csv.parse(C.Csv.tokens(x), C.Quoted{})) : C.Rows()}
      {==}
    case C.Ret{}:
      %tok(h, x, C.Ret{}, e) : {C.Csv.parse(_, C.Quoted{}) == C.Rows.push(h, C.Csv.parse(C.Csv.tokens(x), C.Quoted{})) : C.Rows()}
      {==}
    case C.Other{}:
      %tok(h, x, C.Other{}, e) : {C.Csv.parse(_, C.Quoted{}) == C.Rows.push(h, C.Csv.parse(C.Csv.tokens(x), C.Quoted{})) : C.Rows()}
      {==}

# In a quoted field, an escaped text gives that text.
law quoted:
  for +f: String
  for +rest: String
  {C.Csv.parse(C.Csv.tokens(C.Csv.esc(f, rest)), C.Quoted{}) == C.Rows.pushs(f, C.Csv.parse(C.Csv.tokens(rest), C.Quoted{})) : C.Rows()}

def quoted(f, rest):
  match f:
    case SNil{}:
      {==}
    case SCon{+h, t}:
      %quoted(t, rest) : {C.Csv.parse(C.Csv.tokens(C.Csv.esc(SCon{h, t}, rest)), C.Quoted{}) == C.Rows.push(h, _) : C.Rows()}
      quoted_put(C.Class.of(h), h, C.Csv.esc(t, rest), {==})

# The characters of f, pushed on an empty field, give the field f.
law pushs:
  for +f: String
  for +fs: C.Row()
  for +rs: C.Rows()
  {C.Rows.pushs(f, (SNil{} <> fs) <> rs) == (f <> fs) <> rs : C.Rows()}

def pushs(f, fs, rs):
  match f:
    case SNil{}:
      {==}
    case SCon{+h, t}:
      %pushs(t, fs, rs) : {C.Rows.pushs(SCon{h, t}, (SNil{} <> fs) <> rs) == C.Rows.push(h, _) : C.Rows()}
      {==}

# After the closing quote of a field, the other fields of the line and
# then the rows of rest.
law after:
  for +gs: C.Row()
  for +rest: String
  {C.Csv.parse(C.Csv.tokens(C.Csv.put_after(gs, rest)), C.After{}) == (SNil{} <> gs) <> C.Csv.parse(C.Csv.tokens(rest), C.Start{}) : C.Rows()}

def after(gs, rest):
  match gs:
    case Nil{}:
      {==}
    case +g <> +gt:
      %pushs(g, gt, C.Csv.parse(C.Csv.tokens(rest), C.Start{})) : {C.Csv.parse(C.Csv.tokens(C.Csv.put_after(g <> gt, rest)), C.After{}) == C.Rows.field(_) : C.Rows()}
      %after(gt, rest) : {C.Csv.parse(C.Csv.tokens(C.Csv.put_after(g <> gt, rest)), C.After{}) == C.Rows.field(C.Rows.pushs(g, _)) : C.Rows()}
      %quoted(g, SCon{'"', C.Csv.put_after(gt, rest)}) : {C.Csv.parse(C.Csv.tokens(C.Csv.put_after(g <> gt, rest)), C.After{}) == C.Rows.field(_) : C.Rows()}
      {==}

def Laws.round_trip(rows):
  match rows:
    case Nil{}:
      {==}
    case Nil{} <> rs:
      %Laws.round_trip(rs) : {C.Csv.decode(C.Csv.encode(Nil{} <> rs)) == Nil{} <> _ : C.Rows()}
      {==}
    case (+f <> +fs) <> +rs:
      %Laws.round_trip(rs) : {C.Csv.decode(C.Csv.encode((f <> fs) <> rs)) == (f <> fs) <> _ : C.Rows()}
      %pushs(f, fs, C.Csv.decode(C.Csv.encode(rs))) : {C.Csv.decode(C.Csv.encode((f <> fs) <> rs)) == _ : C.Rows()}
      %after(fs, C.Csv.encode(rs)) : {C.Csv.decode(C.Csv.encode((f <> fs) <> rs)) == C.Rows.pushs(f, _) : C.Rows()}
      %quoted(f, SCon{'"', C.Csv.put_after(fs, C.Csv.encode(rs))}) : {C.Csv.decode(C.Csv.encode((f <> fs) <> rs)) == _ : C.Rows()}
      {==}

# Frames
# ------

law nums_length:
  for +xs: List<&2, String>
  {List.length(&2, String, xs) == List.length(&2, F32, F.Nums.of(xs)) : Nat}

def nums_length(xs):
  match xs:
    case Nil{}:
      {==}
    case h <> t:
      %nums_length(t) : {1n+List.length(&2, String, t) == 1n+_ : Nat}
      {==}

# ok: each field is a number.
law size_put:
  for ok: Bool
  for name: String
  for +xs: List<&2, String>
  {List.length(&2, String, xs) == F.Column.size(F.Column.of.put(ok, name, xs)) : Nat}

def size_put(ok, name, xs):
  match ok:
    case True{}:
      nums_length(xs)
    case False{}:
      {==}

law size_of:
  for name: String
  for +xs: List<&2, String>
  {List.length(&2, String, xs) == F.Column.size(F.Column.of(name, xs)) : Nat}

def size_of(name, xs):
  size_put(F.Nums.all(xs), name, xs)

def Laws.column_size(name, xs):
  Equal.sym(Nat, List.length(&2, String, xs), F.Column.size(F.Column.of(name, xs)), size_of(name, xs))

law heads_length:
  for +rows: List<&2, List<&2, String>>
  {List.length(&2, List<&2, String>, rows) == List.length(&2, String, F.Strs.heads(rows)) : Nat}

def heads_length(rows):
  match rows:
    case Nil{}:
      {==}
    case h <> t:
      %heads_length(t) : {1n+List.length(&2, List<&2, String>, t) == 1n+_ : Nat}
      {==}

law tails_length:
  for +rows: List<&2, List<&2, String>>
  {List.length(&2, List<&2, String>, F.Strs.tails(rows)) == List.length(&2, List<&2, String>, rows) : Nat}

def tails_length(rows):
  match rows:
    case Nil{}:
      {==}
    case h <> t:
      %tails_length(t) : {1n+List.length(&2, List<&2, String>, F.Strs.tails(t)) == 1n+_ : Nat}
      {==}

law is_eq_true:
  for n: Nat
  {True{} == Nat.is_eq(n, n) : Bool}

def is_eq_true(n):
  match n:
    case 0n:
      {==}
    case 1n+p:
      is_eq_true(p)

# Each column has one value for each row.
law cols_fit:
  for names: List<&2, String>
  for +rows: List<&2, List<&2, String>>
  {F.Cols.fit(F.Cols.of(names, rows), List.length(&2, List<&2, String>, rows)) == True{} : Bool}

def cols_fit(names, rows):
  match names:
    case Nil{}:
      {==}
    case +n <> +t:
      %size_of(n, F.Strs.heads(rows)) : {Bool.and(Nat.is_eq(_, List.length(&2, List<&2, String>, rows)), F.Cols.fit(F.Cols.of(t, F.Strs.tails(rows)), List.length(&2, List<&2, String>, rows))) == True{} : Bool}
      %heads_length(rows) : {Bool.and(Nat.is_eq(_, List.length(&2, List<&2, String>, rows)), F.Cols.fit(F.Cols.of(t, F.Strs.tails(rows)), List.length(&2, List<&2, String>, rows))) == True{} : Bool}
      %is_eq_true(List.length(&2, List<&2, String>, rows)) : {Bool.and(_, F.Cols.fit(F.Cols.of(t, F.Strs.tails(rows)), List.length(&2, List<&2, String>, rows))) == True{} : Bool}
      %tails_length(rows) : {F.Cols.fit(F.Cols.of(t, F.Strs.tails(rows)), _) == True{} : Bool}
      cols_fit(t, F.Strs.tails(rows))

def Laws.build_valid(names, rows):
  cols_fit(names, rows)

law ids_length:
  for +names: List<&2, String>
  for +xs: List<&2, String>
  {List.length(&2, U32, F.Codes.ids(names, xs)) == List.length(&2, String, xs) : Nat}

def ids_length(names, xs):
  match xs:
    case Nil{}:
      {==}
    case h <> t:
      %ids_length(names, t) : {1n+List.length(&2, U32, F.Codes.ids(names, t)) == 1n+_ : Nat}
      {==}

def Laws.codes_count(xs):
  ids_length(F.Strs.distinct(xs, Nil{}), xs)
