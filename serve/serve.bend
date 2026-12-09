# serve: the pure part of a model server. A request body holds rows of
# features as CSV (the codec of frame), one row for each line:
#
#   5.1,3.5,1.4,0.2
#   6.7,3.0,5.2,2.3
#
# The answer is JSON: for each row, the class, its name and the
# probability of each class.
#
#   {"run":"…","predictions":[{"class":0,"name":"Iris-setosa","probabilities":[0.97,0.02,0.01]},…]}

import Base
import ../frame/csv.bend as C
import ../learn/learn.bend as L
import ../tensor/tensor.bend as T
import ../track/run.bend as R

def Mat() -> Data:
  List<&2, List<&2, F32>>

type Error is Data:
  NoRows{}
  NotNumber{row: Nat}
  Width{row: Nat, want: Nat, got: Nat}
  Model{message: String}

def Try(-A: Type) -> Type:
  Result<&2, &1, Error, A>

def Try.pure(-A: Type, x: A) -> Try(A):
  Done{x}

def Try.bind(-A: Type, -B: Type, m: Try(A), f: A -> Try(B)) -> Try(B):
  match m:
    case Fail{e}:
      Fail{e}
    case Done{x}:
      f(x)

def Error.show(e: Error) -> String:
  match e:
    case NoRows{}:
      "the body has no rows: send one row of features on each line, for example 5.1,3.5,1.4,0.2"
    case NotNumber{row}:
      "row " ++ Nat.show(row) ++ " has a value that is not a number"
    case Width{row, want, got}:
      "row " ++ Nat.show(row) ++ " has " ++ Nat.show(got) ++ " features; the model takes " ++ Nat.show(want)
    case Model{message}:
      "the model: " ++ message

# The body
# --------

def Rows.show(rows: Mat()) -> C.Rows():
  match rows:
    case Nil{}:
      Nil{}
    case r <> t:
      R.Nums.show(r) <> Rows.show(t)

# The text of rows of features: the body that a client sends.
def Body.text(rows: Mat()) -> String:
  C.Csv.encode(Rows.show(rows))

def Rows.cons(xs: List<&2, F32>, rest: Try(Mat())) -> Try(Mat()):
  match rest:
    case Fail{e}:
      Fail{e}
    case Done{t}:
      Done{xs <> t}

def Rows.put(m: Maybe<&2, List<&2, F32>>, +row: Nat, rest: Try(Mat())) -> Try(Mat()):
  match m:
    case None{}:
      Fail{NotNumber{row}}
    case Some{xs}:
      Rows.cons(xs, rest)

# The numbers of each row. row: the number of the first row (from 1).
def Rows.read(rows: C.Rows(), +row: Nat) -> Try(Mat()):
  match rows:
    case Nil{}:
      Done{Nil{}}
    case fs <> t:
      Rows.put(R.Nums.read(fs), row, Rows.read(t, 1n+row))

# The rows of features of a body.
def Body.read(text: String) -> Try(Mat()):
  Rows.read(C.Csv.decode(text), 1n)

# The width of the rows
# ---------------------

def Width.put(ok: Bool, r: List<&2, F32>, +row: Nat, +want: Nat, +got: Nat,
  rest: Try(Mat())) -> Try(Mat()):
  match ok:
    case True{}:
      Rows.cons(r, rest)
    case False{}:
      Fail{Width{row, want, got}}

# The rows when each one has want features; else the first row that does
# not. row: the number of the first row.
def Width.check(rows: Mat(), +want: Nat, +row: Nat) -> Try(Mat()):
  match rows:
    case Nil{}:
      Done{Nil{}}
    case +r <> t:
      +got = List.length(&2, F32, r)
      Width.put(Nat.is_eq(got, want), r, row, want, got, Width.check(t, want, 1n+row))

# The count of features that the model takes: the width of w.
def Model.width(m: L.Model) -> Nat:
  Maybe.default(&2, Nat, List.get(&2, Nat, T.Tensor.shape(L.Model.w(m)), 1n), 0n)

def Model.classes(m: L.Model) -> Nat:
  Maybe.default(&2, Nat, List.get(&2, Nat, T.Tensor.shape(L.Model.w(m)), 0n), 0n)

# Answers
# -------

# The answer for one row: the class, its name, and the probability of
# each class.
type Answer is Data:
  Answer{index: U32, name: String, probs: List<&2, F32>}

def Names.at(+names: List<&2, String>, +i: U32) -> String:
  Maybe.default(&2, String, List.get(&2, String, names, U32.to_nat(i)), U32.show(i))

def Answers.go(rows: Mat(), ids: List<&2, U32>, +names: List<&2, String>) ->
  List<&2, Answer>:
  match rows ids:
    case r <> rt +i <> it:
      Answer{i, Names.at(names, i), r} <> Answers.go(rt, it, names)
    case _ _:
      Nil{}

# One answer for each row of probabilities. A class with no name gets its
# number as its name.
def Answers.of(+probs: Mat(), +names: List<&2, String>) -> List<&2, Answer>:
  Answers.go(probs, L.Rows.argmax(probs), names)

def Probs.rows(r: T.Try(Mat())) -> Try(Mat()):
  match r:
    case Fail{e}:
      Fail{Model{T.Error.show(e)}}
    case Done{rows}:
      Done{rows}

def Probs.of(r: L.Try(T.Tensor)) -> Try(Mat()):
  match r:
    case Fail{e}:
      Fail{Model{L.Error.show(e)}}
    case Done{t}:
      Probs.rows(T.Tensor.rows(t))

def Probs.matrix(+m: L.Model, r: T.Try(T.Tensor)) -> Try(Mat()):
  match r:
    case Fail{e}:
      Fail{Model{T.Error.show(e)}}
    case Done{x}:
      Probs.of(L.Model.probs(m, x))

def Rows.some(rows: Mat()) -> Try(Mat()):
  match rows:
    case Nil{}:
      Fail{NoRows{}}
    case r <> t:
      Done{r <> t}

# The answers for the rows of a body.
def Predict.body(+m: L.Model, +names: List<&2, String>, text: String) ->
  Try(List<&2, Answer>):
  do Try<List<&2, Answer>>:
    read : Mat() <- Body.read(text)
    some : Mat() <- Rows.some(read)
    +rows : Mat() <- Width.check(some, Model.width(m), 1n)
    +probs : Mat() <- Probs.matrix(m, T.Tensor.matrix(rows))
    return Answers.of(probs, names)

# JSON
# ----

def Json.hex(+v: U32) -> Char:
  Char.from_u32(Bool.pick(U32, U32.is_lt(v, 10), (v + 48 : U32), (v + 87 : U32)))

def Json.char(+c: Char) -> String:
  +n = Char.to_u32(c)
  Bool.pick(String, Char.is_eq(c, '"'), "\\\"",
    Bool.pick(String, U32.is_eq(n, 92), "\\\\",
      Bool.pick(String, U32.is_eq(n, 10), "\\n",
        Bool.pick(String, U32.is_lt(n, 32),
          SCon{'\\', SCon{'u', SCon{'0', SCon{'0', SCon{Json.hex((n >> 4n : U32)),
            SCon{Json.hex((n .&. 15 : U32)), SNil{}}}}}}},
          SCon{c, SNil{}}))))

def Json.chars(s: String) -> String:
  match s:
    case SNil{}:
      SNil{}
    case SCon{+c, t}:
      String.append(Json.char(c), Json.chars(t))

# A JSON string: the text in quotes, with ", \ and control characters
# escaped.
def Json.str(s: String) -> String:
  "\"" ++ Json.chars(s) ++ "\""

# A JSON number. inf and nan, which JSON does not have, give null.
def Json.num(+x: F32) -> String:
  +s = F32.show(x)
  Bool.pick(String, Bool.or(String.contains(s, "inf"), String.contains(s, "nan")), "null", s)

def Json.nums(xs: List<&2, F32>) -> String:
  match xs:
    case Nil{}:
      ""
    case h <> Nil{}:
      Json.num(h)
    case h <> t:
      Json.num(h) ++ "," ++ Json.nums(t)

def Answer.json(a: Answer) -> String:
  match a:
    case Answer{i, name, probs}:
      "{\"class\":" ++ U32.show(i) ++ ",\"name\":" ++ Json.str(name) ++
        ",\"probabilities\":[" ++ Json.nums(probs) ++ "]}"

def Answers.json(xs: List<&2, Answer>) -> String:
  match xs:
    case Nil{}:
      ""
    case h <> Nil{}:
      Answer.json(h)
    case h <> t:
      Answer.json(h) ++ "," ++ Answers.json(t)

# The text of the answers of a run.
def Reply.json(run: String, xs: List<&2, Answer>) -> String:
  "{\"run\":" ++ Json.str(run) ++ ",\"predictions\":[" ++ Answers.json(xs) ++ "]}\n"

def Reply.error(e: Error) -> String:
  "{\"error\":" ++ Json.str(Error.show(e)) ++ "}\n"

def Names.json(ns: List<&2, String>) -> String:
  match ns:
    case Nil{}:
      ""
    case h <> Nil{}:
      Json.str(h)
    case h <> t:
      Json.str(h) ++ "," ++ Names.json(t)

# The facts of the model of a run, for GET /.
def Reply.model(run: String, +m: L.Model, names: List<&2, String>) -> String:
  "{\"run\":" ++ Json.str(run) ++ ",\"features\":" ++ Nat.show(Model.width(m)) ++
    ",\"classes\":[" ++ Names.json(names) ++ "]}\n"
