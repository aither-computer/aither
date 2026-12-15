# The run-time checks of serve. Run from the root of the repository:
# bend serve/check.bend
#
# The checks train a classifier on examples/iris.csv, as track does, and
# ask the pure part of the server for predictions.

import Base
import ../frame/frame.bend as F
import ../frame/file.bend as Files
import ../frame/learn.bend as Adapt
import ../learn/learn.bend as L
import ../tensor/tensor.bend as T
import ./serve.bend as V
import ./server.bend as S
import ../http/client.bend as C

type Check is Data:
  Check{name: String, ok: Bool}

def names() -> List<&2, String>:
  ["Iris-setosa", "Iris-versicolor", "Iris-virginica"]

def json.of(r: V.Try(List<&2, V.Answer>)) -> String:
  match r:
    case Fail{e}:
      V.Reply.error(e)
    case Done{xs}:
      V.Reply.json("r1", xs)

def json(+m: L.Model, body: String) -> String:
  json.of(V.Predict.body(m, names(), body))

def count(r: V.Try(V.Mat())) -> Nat:
  match r:
    case Fail{e}:
      0n
    case Done{rows}:
      List.length(&2, List<&2, F32>, rows)

def error(r: V.Try(V.Mat())) -> String:
  match r:
    case Fail{e}:
      V.Error.show(e)
    case Done{rows}:
      ""

def U32s.eq(a: List<&2, U32>, b: List<&2, U32>) -> Bool:
  match a b:
    case Nil{} Nil{}:
      True{}
    case x <> xt y <> yt:
      Bool.and(U32.is_eq(x, y), U32s.eq(xt, yt))
    case _ _:
      False{}

def classes(xs: List<&2, V.Answer>) -> List<&2, U32>:
  match xs:
    case Nil{}:
      Nil{}
    case V.Answer{i, n, ps} <> t:
      i <> classes(t)

def answers(r: V.Try(List<&2, V.Answer>)) -> List<&2, U32>:
  match r:
    case Fail{e}:
      Nil{}
    case Done{xs}:
      classes(xs)

def predictions(r: L.Try(List<&2, U32>)) -> List<&2, U32>:
  match r:
    case Fail{e}:
      Nil{}
    case Done{ps}:
      ps

def predict(+m: L.Model, r: L.Try(T.Tensor)) -> List<&2, U32>:
  match r:
    case Fail{e}:
      Nil{}
    case Done{x}:
      predictions(L.Model.predict(m, x))

def rows(xs: List<&2, L.Example>) -> V.Mat():
  match xs:
    case Nil{}:
      Nil{}
    case L.Example{x, y} <> t:
      x <> rows(t)

def checks() -> List<&2, Check>:
  [
    Check{"a body gives its rows", Nat.is_eq(count(V.Body.read("5.1,3.5,1.4,0.2\n6.7,3,5.2,2.3\n")), 2n)},
    Check{"a body with no line end at its end", Nat.is_eq(count(V.Body.read("1,2")), 1n)},
    Check{"a value that is not a number names its row: " ++ error(V.Body.read("1,2\n3,x\n")),
      String.eq(error(V.Body.read("1,2\n3,x\n")), "row 2 has a value that is not a number")},
    Check{"the rows that a client writes are read back",
      Nat.is_eq(count(V.Body.read(V.Body.text([[5.1, 3.5], [0.25, 7.0]]))), 2n)},
    Check{"a row with the wrong width names its row and the counts",
      String.eq(error(V.Width.check([[1.0, 2.0, 3.0, 4.0], [1.0, 2.0, 3.0]], 4n, 1n)),
        "row 2 has 3 features; the model takes 4")},
    Check{"JSON strings escape quotes, backslashes and control characters",
      String.eq(V.Json.str("a\"b\\c\nd" ++ SCon{Char.from_u32(1), SNil{}}), "\"a\\\"b\\\\c\\nd\\u0001\"")},
    Check{"a class with no name gets its number", String.eq(V.Names.at(["a"], 2), "2")}
  ]

# Iris
# ----

def iris.answers(+m: L.Model, +test: List<&2, L.Example>) -> List<&2, Check>:
  +flower = json(m, "5.1,3.5,1.4,0.2\n")
  +short = json(m, "5.1,3.5,1.4\n")
  [
    Check{"one Iris flower gets a class name and three probabilities: " ++ String.trim(flower),
      Bool.and(String.contains(flower, "\"name\":\"Iris-setosa\""),
        String.contains(flower, "\"probabilities\":["))},
    Check{"three measurements give an error with the correct count: " ++ String.trim(short),
      String.contains(short, "the model takes 4")},
    Check{"the server gives the classes of the model to the 30 test rows",
      U32s.eq(answers(V.Predict.body(m, names(), V.Body.text(rows(test)))),
        predict(m, L.Model.features(test)))}
  ]

def iris.fit(r: L.Try(L.Fit), +test: List<&2, L.Example>) -> List<&2, Check>:
  match r:
    case Fail{e}:
      [Check{"iris fit: " ++ L.Error.show(e), False{}}]
    case Done{fit}:
      iris.answers(L.Fit.model(fit), test)

def iris.split(+s: L.Split) -> List<&2, Check>:
  iris.fit(L.Model.fit(L.Config{3n, 300n, 0.1}, L.Split.train(s)), L.Split.test(s))

def iris.examples(r: L.Try(List<&2, L.Example>)) -> List<&2, Check>:
  match r:
    case Fail{e}:
      [Check{"iris examples: " ++ L.Error.show(e), False{}}]
    case Done{xs}:
      iris.split(L.Split.of(xs, 30n, 7))

def iris(r: F.Try(F.Frame)) -> List<&2, Check>:
  match r:
    case Fail{e}:
      [Check{"iris loads: " ++ F.Error.show(e), False{}}]
    case Done{+f}:
      iris.examples(Adapt.Data.frame(f, "target"))

# The server over HTTP, in this program: one request to POST /predict.
def ask.reply(r: C.Try(C.Reply)) -> List<&2, Check>:
  match r:
    case Fail{e}:
      [Check{"the server answers over HTTP: " ++ e, False{}}]
    case Done{+reply}:
      [Check{"the server answers over HTTP: " ++ C.Reply.status(reply) ++ " " ++ String.trim(C.Reply.body(reply)),
        Bool.and(String.eq(C.Reply.status(reply), "200 OK"),
          String.contains(C.Reply.body(reply), "\"name\":\"Iris-setosa\""))}]

def ask.fit(r: L.Try(L.Fit), +port: U32) -> IO(List<&2, Check>):
  match r:
    case Fail{e}:
      IO.pure(List<&2, Check>, [Check{"iris fit: " ++ L.Error.show(e), False{}}])
    case Done{fit}:
      IO.bind(C.Try(C.Reply), List<&2, Check>,
        S.Serve.ask(S.Config{"r1", L.Fit.model(fit), names(), port}, "5.1,3.5,1.4,0.2\n"),
        rep => IO.pure(List<&2, Check>, ask.reply(rep)))

def ask.examples(r: L.Try(List<&2, L.Example>), +port: U32) -> IO(List<&2, Check>):
  match r:
    case Fail{e}:
      IO.pure(List<&2, Check>, [Check{"iris examples: " ++ L.Error.show(e), False{}}])
    case Done{xs}:
      ask.fit(L.Model.fit(L.Config{3n, 300n, 0.1}, L.Split.train(L.Split.of(xs, 30n, 7))), port)

def ask(r: F.Try(F.Frame), +port: U32) -> IO(List<&2, Check>):
  match r:
    case Fail{e}:
      IO.pure(List<&2, Check>, [Check{"iris loads: " ++ F.Error.show(e), False{}}])
    case Done{+f}:
      ask.examples(Adapt.Data.frame(f, "target"), port)

def port(r: Result<&1, &1, U32 & String, U32>) -> U32:
  match r:
    case Fail{e}:
      21000
    case Done{n}:
      (21000 + (n % 9000) : U32)

def line(name: String, ok: Bool) -> String:
  Bool.pick(String, ok, "ok    ", "FAIL  ") ++ name

def report(cs: List<&2, Check>, failed: U32) -> IO(U32):
  match cs:
    case Nil{}:
      IO.pure(U32, failed)
    case Check{name, +ok} <> t:
      IO.bind(Unit, U32, IO.print(line(name, ok)),
        u => report(t, (failed + Bool.to_u32(Bool.not(ok)) : U32)))

def run() -> IO(U32):
  do IO<U32>:
    r : F.Try(F.Frame) <- Files.Frame.load("examples/iris.csv")
    r2 : F.Try(F.Frame) <- Files.Frame.load("examples/iris.csv")
    n : Result<&1, &1, U32 & String, U32> <- IO.random_u32()
    http : List<&2, Check> <- ask(r2, port(n))
    report(List.append(&2, Check, checks(), List.append(&2, Check, iris(r), http)), 0)

def end(failed: U32) -> IO(Unit):
  IO.exit(U32.min(failed, 1))

def main() -> IO(Unit):
  IO.bind(U32, Unit, run(), end)
