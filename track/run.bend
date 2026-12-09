# Runs: the record of an experiment, and its file format.
#
# A run has an id, a name, a start time, its parameters, its metrics and
# a model: a list of named tensors. On disk a run is a CSV file with one
# row for each part:
#
#   "run","1796000000-3141592653","iris","1796000000"
#   "param","rate","num","0.1"
#   "param","data","text","examples/iris.csv"
#   "metric","loss","0","1.0986116"
#   "tensor","b","1","3","0.31","0.84","-1.15"
#
# A tensor row has the rank, then the shape, then the data. The parser
# accepts the rows of the parts in any order after the run row.
#
# The functions are pure. track.bend reads and writes the files.

import Base
import ../frame/csv.bend as C
import ../tensor/tensor.bend as T

# The value of a parameter: a number or a text.
type Value is Data:
  Num{x: F32}
  Txt{s: String}

type Param is Data:
  Param{name: String, value: Value}

# The value of a metric at a step of the training.
type Metric is Data:
  Metric{name: String, step: Nat, value: F32}

# A named tensor of a model.
type Item is Data:
  Item{name: String, tensor: T.Tensor}

# start: seconds since 1970-01-01 UTC.
type Run is Data:
  Run{id: String, name: String, start: Nat, params: List<&2, Param>,
    metrics: List<&2, Metric>, model: List<&2, Item>}

type Error is Data:
  NoHead{}
  Bad{fields: List<&2, String>}
  NoFile{path: String}
  NoWrite{path: String}
  NoItem{name: String}
  Shape{message: String}

# Results
# -------

# The result of an operation that can fail. It is a monad: use it in a
# `do Try<A>:` block.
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

# Making runs
# -----------

# A run with no parameters, metrics or model.
def Run.new(id: String, name: String, start: Nat) -> Run:
  Run{id, name, start, Nil{}, Nil{}, Nil{}}

def Run.id(r: Run) -> String:
  match r:
    case Run{id, name, start, params, metrics, model}:
      id

def Run.name(r: Run) -> String:
  match r:
    case Run{id, name, start, params, metrics, model}:
      name

def Run.start(r: Run) -> Nat:
  match r:
    case Run{id, name, start, params, metrics, model}:
      start

def Run.params(r: Run) -> List<&2, Param>:
  match r:
    case Run{id, name, start, params, metrics, model}:
      params

def Run.metrics(r: Run) -> List<&2, Metric>:
  match r:
    case Run{id, name, start, params, metrics, model}:
      metrics

def Run.model(r: Run) -> List<&2, Item>:
  match r:
    case Run{id, name, start, params, metrics, model}:
      model

# The run with one more parameter.
def Run.param(r: Run, p: Param) -> Run:
  match r:
    case Run{id, name, start, params, metrics, model}:
      Run{id, name, start, List.append(&2, Param, params, [p]), metrics, model}

def Run.num(r: Run, name: String, x: F32) -> Run:
  Run.param(r, Param{name, Num{x}})

def Run.text(r: Run, name: String, s: String) -> Run:
  Run.param(r, Param{name, Txt{s}})

def Run.classes.go(names: List<&2, String>, r: Run, +i: Nat) -> Run:
  match names:
    case Nil{}:
      r
    case n <> t:
      Run.classes.go(t, Run.text(r, "class " ++ Nat.show(i), n), 1n+i)

# The run with the names of the classes of its model: the text params
# "class 0", "class 1", ... A server gives the name of a class with them.
def Run.classes(r: Run, names: List<&2, String>) -> Run:
  Run.classes.go(names, r, 0n)

def Params.class.put(keep: Bool, s: String, rest: List<&2, String>) -> List<&2, String>:
  match keep:
    case True{}:
      s <> rest
    case False{}:
      rest

def Params.classes(ps: List<&2, Param>) -> List<&2, String>:
  match ps:
    case Nil{}:
      Nil{}
    case Param{n, Txt{s}} <> t:
      Params.class.put(String.starts_with(n, "class "), s, Params.classes(t))
    case Param{n, Num{x}} <> t:
      Params.classes(t)

# The class names of a run, in the order of the classes. Empty when the
# run has none.
def Run.class_names(r: Run) -> List<&2, String>:
  match r:
    case Run{id, name, start, params, metrics, model}:
      Params.classes(params)

# The run with more metrics.
def Run.add(r: Run, ms: List<&2, Metric>) -> Run:
  match r:
    case Run{id, name, start, params, metrics, model}:
      Run{id, name, start, params, List.append(&2, Metric, metrics, ms), model}

def Run.metric(r: Run, name: String, step: Nat, value: F32) -> Run:
  Run.add(r, [Metric{name, step, value}])

# The metrics of a list of values, at the steps from step on.
def Series.of(xs: List<&2, F32>, +name: String, +step: Nat) ->
  List<&2, Metric>:
  match xs:
    case Nil{}:
      Nil{}
    case h <> t:
      Metric{name, step, h} <> Series.of(t, name, 1n+step)

# The run with one metric for each value, at the steps 0, 1, 2 and on.
def Run.series(r: Run, name: String, xs: List<&2, F32>) -> Run:
  Run.add(r, Series.of(xs, name, 0n))

# The run with one more tensor in its model.
def Run.tensor(r: Run, item: String, t: T.Tensor) -> Run:
  match r:
    case Run{id, name, start, params, metrics, model}:
      Run{id, name, start, params, metrics,
        List.append(&2, Item, model, [Item{item, t}])}

def Items.find(xs: List<&2, Item>, +name: String) -> Try(T.Tensor):
  match xs:
    case Nil{}:
      Fail{NoItem{name}}
    case Item{+n, +t} <> rest:
      Bool.pick(Unit -> Try(T.Tensor), String.eq(n, name),
        u => Done{t},
        u => Items.find(rest, name))(Unit{})

# The tensor of the model with this name.
def Run.item(r: Run, name: String) -> Try(T.Tensor):
  Items.find(Run.model(r), name)

# The last metrics
# ----------------

def Lasts.put(ms: List<&2, Metric>, m: Metric) -> List<&2, Metric>:
  match ms m:
    case Nil{} _:
      [m]
    case Metric{+n, +s, +v} <> +t Metric{+mn, +ms2, +mv}:
      Bool.pick(Unit -> List<&2, Metric>, String.eq(n, mn),
        u => Bool.pick(Metric, Nat.is_gt(s, ms2), Metric{n, s, v},
          Metric{mn, ms2, mv}) <> t,
        u => Metric{n, s, v} <> Lasts.put(t, Metric{mn, ms2, mv}))(Unit{})

def Lasts.go(ms: List<&2, Metric>, acc: List<&2, Metric>) -> List<&2, Metric>:
  match ms:
    case Nil{}:
      acc
    case h <> t:
      Lasts.go(t, Lasts.put(acc, h))

# The metric of the last step of each name, in the order of their first
# place. When two have the same step, the later one.
def Run.lasts(r: Run) -> List<&2, Metric>:
  Lasts.go(Run.metrics(r), Nil{})

# The file format
# ---------------

def Nums.show(xs: List<&2, F32>) -> List<&2, String>:
  match xs:
    case Nil{}:
      Nil{}
    case h <> t:
      F32.show(h) <> Nums.show(t)

# The numbers as text, then rest.
def Nats.show(xs: List<&2, Nat>, rest: List<&2, String>) -> List<&2, String>:
  match xs:
    case Nil{}:
      rest
    case h <> t:
      Nat.show(h) <> Nats.show(t, rest)

def Value.row(v: Value) -> List<&2, String>:
  match v:
    case Num{x}:
      ["num", F32.show(x)]
    case Txt{s}:
      ["text", s]

def Param.row(p: Param) -> List<&2, String>:
  match p:
    case Param{name, value}:
      "param" <> name <> Value.row(value)

def Metric.row(m: Metric) -> List<&2, String>:
  match m:
    case Metric{name, step, value}:
      ["metric", name, Nat.show(step), F32.show(value)]

def Item.row(i: Item) -> List<&2, String>:
  match i:
    case Item{name, T.Tensor{+shape, data}}:
      "tensor" <> name <> Nat.show(List.length(&2, Nat, shape)) <>
        Nats.show(shape, Nums.show(data))

def Params.rows(ps: List<&2, Param>, rest: C.Rows()) -> C.Rows():
  match ps:
    case Nil{}:
      rest
    case h <> t:
      Param.row(h) <> Params.rows(t, rest)

def Metrics.rows(ms: List<&2, Metric>, rest: C.Rows()) -> C.Rows():
  match ms:
    case Nil{}:
      rest
    case h <> t:
      Metric.row(h) <> Metrics.rows(t, rest)

def Items.rows(xs: List<&2, Item>, rest: C.Rows()) -> C.Rows():
  match xs:
    case Nil{}:
      rest
    case h <> t:
      Item.row(h) <> Items.rows(t, rest)

# The rows of a run: the run row, the parameters, the metrics, the model.
def Run.rows(r: Run) -> C.Rows():
  match r:
    case Run{id, name, start, params, metrics, model}:
      ["run", id, name, Nat.show(start)] <>
        Params.rows(params, Metrics.rows(metrics, Items.rows(model, Nil{})))

# The text of a run file.
def Run.write(r: Run) -> String:
  C.Csv.encode(Run.rows(r))

# The parser
# ----------

# A row after the run row.
type Entry is Data:
  EParam{p: Param}
  EMetric{m: Metric}
  EItem{i: Item}

type Tag is Data:
  TParam{}
  TMetric{}
  TTensor{}
  TOther{}

def Tag.of(+s: String) -> Tag:
  Bool.pick(Tag, String.eq(s, "param"), TParam{},
    Bool.pick(Tag, String.eq(s, "metric"), TMetric{},
      Bool.pick(Tag, String.eq(s, "tensor"), TTensor{}, TOther{})))

def Value.num(+row: List<&2, String>, m: Maybe<&2, F32>) -> Try(Value):
  match m:
    case None{}:
      Fail{Bad{row}}
    case Some{x}:
      Done{Num{x}}

def Value.of(num: Bool, text: Bool, +row: List<&2, String>, +v: String) ->
  Try(Value):
  match num text:
    case True{} _:
      Value.num(row, F32.read(v))
    case False{} True{}:
      Done{Txt{v}}
    case False{} False{}:
      Fail{Bad{row}}

def Param.put(name: String, r: Try(Value)) -> Try(Entry):
  match r:
    case Fail{e}:
      Fail{e}
    case Done{v}:
      Done{EParam{Param{name, v}}}

def Param.of(+row: List<&2, String>, fields: List<&2, String>) -> Try(Entry):
  match fields:
    case name <> +kind <> v <> Nil{}:
      Param.put(name, Value.of(String.eq(kind, "num"), String.eq(kind, "text"),
        row, v))
    case _:
      Fail{Bad{row}}

def Metric.put(+row: List<&2, String>, name: String, s: Maybe<&2, Nat>,
  v: Maybe<&2, F32>) -> Try(Entry):
  match s v:
    case Some{n} Some{x}:
      Done{EMetric{Metric{name, n, x}}}
    case _ _:
      Fail{Bad{row}}

def Metric.of(+row: List<&2, String>, fields: List<&2, String>) -> Try(Entry):
  match fields:
    case name <> step <> v <> Nil{}:
      Metric.put(row, name, Nat.read(step), F32.read(v))
    case _:
      Fail{Bad{row}}

def Nums.put(m: Maybe<&2, F32>, r: Maybe<&2, List<&2, F32>>) ->
  Maybe<&2, List<&2, F32>>:
  match m r:
    case Some{x} Some{xs}:
      Some{x <> xs}
    case _ _:
      None{}

# The numbers of the fields. None when a field is not a number.
def Nums.read(fs: List<&2, String>) -> Maybe<&2, List<&2, F32>>:
  match fs:
    case Nil{}:
      Some{Nil{}}
    case h <> t:
      Nums.put(F32.read(h), Nums.read(t))

# The first fields as numbers, and the fields after them.
type Cut is Data:
  Cut{nats: List<&2, Nat>, rest: List<&2, String>}

def Cut.put(m: Maybe<&2, Nat>, r: Maybe<&2, Cut>) -> Maybe<&2, Cut>:
  match m r:
    case Some{x} Some{Cut{ns, rest}}:
      Some{Cut{x <> ns, rest}}
    case _ _:
      None{}

# The first n fields as numbers, and the fields after them.
def Nats.cut(n: Nat, fs: List<&2, String>) -> Maybe<&2, Cut>:
  match n:
    case 0n:
      Some{Cut{Nil{}, fs}}
    case 1n+p:
      match fs:
        case Nil{}:
          None{}
        case h <> t:
          Cut.put(Nat.read(h), Nats.cut(p, t))

def Item.data(+row: List<&2, String>, name: String, shape: List<&2, Nat>,
  d: Maybe<&2, List<&2, F32>>) -> Try(Entry):
  match d:
    case None{}:
      Fail{Bad{row}}
    case Some{data}:
      Done{EItem{Item{name, T.Tensor{shape, data}}}}

def Item.split(+row: List<&2, String>, name: String, c: Maybe<&2, Cut>) ->
  Try(Entry):
  match c:
    case None{}:
      Fail{Bad{row}}
    case Some{Cut{shape, ds}}:
      Item.data(row, name, shape, Nums.read(ds))

def Item.cut(+row: List<&2, String>, name: String, r: Maybe<&2, Nat>,
  rest: List<&2, String>) -> Try(Entry):
  match r:
    case None{}:
      Fail{Bad{row}}
    case Some{n}:
      Item.split(row, name, Nats.cut(n, rest))

def Item.of(+row: List<&2, String>, fields: List<&2, String>) -> Try(Entry):
  match fields:
    case name <> rank <> rest:
      Item.cut(row, name, Nat.read(rank), rest)
    case _:
      Fail{Bad{row}}

def Row.entry.go(tag: Tag, +row: List<&2, String>, fields: List<&2, String>) ->
  Try(Entry):
  match tag:
    case TParam{}:
      Param.of(row, fields)
    case TMetric{}:
      Metric.of(row, fields)
    case TTensor{}:
      Item.of(row, fields)
    case TOther{}:
      Fail{Bad{row}}

# The part of a row after the run row.
def Row.entry(row: List<&2, String>) -> Try(Entry):
  match row:
    case Nil{}:
      Fail{Bad{Nil{}}}
    case +h <> +t:
      Row.entry.go(Tag.of(h), h <> t, t)

type Parts is Data:
  Parts{params: List<&2, Param>, metrics: List<&2, Metric>,
    model: List<&2, Item>}

def Body.put(e: Try(Entry), r: Try(Parts)) -> Try(Parts):
  match e r:
    case Fail{x} _:
      Fail{x}
    case Done{_} Fail{x}:
      Fail{x}
    case Done{EParam{p}} Done{Parts{ps, ms, xs}}:
      Done{Parts{p <> ps, ms, xs}}
    case Done{EMetric{m}} Done{Parts{ps, ms, xs}}:
      Done{Parts{ps, m <> ms, xs}}
    case Done{EItem{i}} Done{Parts{ps, ms, xs}}:
      Done{Parts{ps, ms, i <> xs}}

# The parts of the rows after the run row.
def Body.of(rows: C.Rows()) -> Try(Parts):
  match rows:
    case Nil{}:
      Done{Parts{Nil{}, Nil{}, Nil{}}}
    case h <> t:
      Body.put(Row.entry(h), Body.of(t))

type Head is Data:
  Head{id: String, name: String, start: Nat}

def Run.head.put(ok: Bool, id: String, name: String, s: Maybe<&2, Nat>) ->
  Try(Head):
  match ok s:
    case True{} Some{n}:
      Done{Head{id, name, n}}
    case _ _:
      Fail{NoHead{}}

def Run.head(row: List<&2, String>) -> Try(Head):
  match row:
    case tag <> id <> name <> start <> Nil{}:
      Run.head.put(String.eq(tag, "run"), id, name, Nat.read(start))
    case _:
      Fail{NoHead{}}

def Run.of.put(h: Try(Head), b: Try(Parts)) -> Try(Run):
  match h b:
    case Fail{e} _:
      Fail{e}
    case Done{_} Fail{e}:
      Fail{e}
    case Done{Head{id, name, start}} Done{Parts{ps, ms, xs}}:
      Done{Run{id, name, start, ps, ms, xs}}

# The run of the rows of a run file.
def Run.of(rows: C.Rows()) -> Try(Run):
  match rows:
    case Nil{}:
      Fail{NoHead{}}
    case h <> t:
      Run.of.put(Run.head(h), Body.of(t))

# The run of the text of a run file.
def Run.read(text: String) -> Try(Run):
  Run.of(C.Csv.decode(text))

# Exact numbers
# -------------
#
# The file holds each number as text. These checks tell if each number of
# a run comes back from its text with the same bits.

def Num.exact.go(+x: F32, m: Maybe<&2, F32>) -> Bool:
  match m:
    case None{}:
      False{}
    case Some{y}:
      U32.is_eq(F32.bits(x), F32.bits(y))

def Num.exact(+x: F32) -> Bool:
  Num.exact.go(x, F32.read(F32.show(x)))

def Nat.exact.go(+n: Nat, m: Maybe<&2, Nat>) -> Bool:
  match m:
    case None{}:
      False{}
    case Some{k}:
      Nat.is_eq(n, k)

def Nat.exact(+n: Nat) -> Bool:
  Nat.exact.go(n, Nat.read(Nat.show(n)))

def Nums.exact(xs: List<&2, F32>) -> Bool:
  match xs:
    case Nil{}:
      True{}
    case h <> t:
      Bool.and(Num.exact(h), Nums.exact(t))

def Nats.exact(xs: List<&2, Nat>) -> Bool:
  match xs:
    case Nil{}:
      True{}
    case h <> t:
      Bool.and(Nat.exact(h), Nats.exact(t))

def Value.exact(v: Value) -> Bool:
  match v:
    case Num{x}:
      Num.exact(x)
    case Txt{s}:
      True{}

def Params.exact(ps: List<&2, Param>) -> Bool:
  match ps:
    case Nil{}:
      True{}
    case Param{n, v} <> t:
      Bool.and(Value.exact(v), Params.exact(t))

def Metrics.exact(ms: List<&2, Metric>) -> Bool:
  match ms:
    case Nil{}:
      True{}
    case Metric{n, s, v} <> t:
      Bool.and(Bool.and(Nat.exact(s), Num.exact(v)), Metrics.exact(t))

def Items.exact(xs: List<&2, Item>) -> Bool:
  match xs:
    case Nil{}:
      True{}
    case Item{n, T.Tensor{+shape, data}} <> t:
      Bool.and(Bool.and(Nat.exact(List.length(&2, Nat, shape)),
        Bool.and(Nats.exact(shape), Nums.exact(data))), Items.exact(t))

# True when each number of the run comes back from its text.
def Run.exact(r: Run) -> Bool:
  match r:
    case Run{id, name, start, params, metrics, model}:
      Bool.and(Nat.exact(start), Bool.and(Params.exact(params),
        Bool.and(Metrics.exact(metrics), Items.exact(model))))

# Text
# ----

def Error.show(e: Error) -> String:
  match e:
    case NoHead{}:
      "the file does not start with a run row"
    case Bad{fields}:
      "a row cannot be read: " ++ String.join(fields, ",")
    case NoFile{path}:
      "the file " ++ path ++ " cannot be read"
    case NoWrite{path}:
      "the file " ++ path ++ " cannot be written"
    case NoItem{name}:
      "the model has no tensor " ++ name
    case Shape{message}:
      message

def Value.show(v: Value) -> String:
  match v:
    case Num{x}:
      F32.show(x)
    case Txt{s}:
      s

def Params.show(ps: List<&2, Param>) -> List<&2, String>:
  match ps:
    case Nil{}:
      Nil{}
    case Param{n, v} <> t:
      (n ++ " = " ++ Value.show(v)) <> Params.show(t)

def Metrics.show(ms: List<&2, Metric>) -> List<&2, String>:
  match ms:
    case Nil{}:
      Nil{}
    case Metric{n, s, v} <> t:
      (n ++ " = " ++ F32.show(v) ++ " (step " ++ Nat.show(s) ++ ")") <>
        Metrics.show(t)

def Items.show(xs: List<&2, Item>) -> List<&2, String>:
  match xs:
    case Nil{}:
      Nil{}
    case Item{n, t} <> rest:
      (n ++ " " ++ T.Shape.show(T.Tensor.shape(t))) <> Items.show(rest)

# A short text: the run, its parameters, its last metrics and the shapes
# of its model.
def Run.show(+r: Run) -> String:
  String.join([
    "run " ++ Run.id(r) ++ ": " ++ Run.name(r),
    "params: " ++ String.join(Params.show(Run.params(r)), ", "),
    "metrics: " ++ String.join(Metrics.show(Run.lasts(r)), ", "),
    "model: " ++ String.join(Items.show(Run.model(r)), ", ")], "\n")
