# The proofs of the laws in LAWS.bend. Run: bend track/PROOF.bend
#
# The rows of a run go to CSV text and back with no change: that is the
# law round_trip of frame. The proofs here show that the rows of a run give
# the run back. Each lemma has the simple side first, so that a rewrite
# with it replaces the computed side.

import Base
import ../frame/csv.bend as C
import ../frame/LAWS.bend as FrameLaws
import ../frame/PROOF.bend as FrameProof
import ../tensor/tensor.bend as T
import ./run.bend as R
import ./LAWS.bend as Laws

# Numbers
# -------

law nums_read:
  for +xs: List<&2, F32>
  for ok: Laws.Fits.nums(xs)
  {Some{xs} == R.Nums.read(R.Nums.show(xs)) : Maybe<&2, List<&2, F32>>}

def nums_read(xs, ok):
  match xs:
    case Nil{}:
      {==}
    case +h <> +t:
      (e, rest) = ok
      %nums_read(t, rest) : {Some{h <> t} == R.Nums.put(F32.read(F32.show(h)), _) : Maybe<&2, List<&2, F32>>}
      %e : {Some{h <> t} == R.Nums.put(_, Some{t}) : Maybe<&2, List<&2, F32>>}
      {==}

law cut_show:
  for +shape: List<&2, Nat>
  for +rest: List<&2, String>
  for ok: Laws.Fits.nats(shape)
  {Some{R.Cut{shape, rest}} == R.Nats.cut(List.length(&2, Nat, shape), R.Nats.show(shape, rest)) : Maybe<&2, R.Cut>}

def cut_show(shape, rest, ok):
  match shape:
    case Nil{}:
      {==}
    case +h <> +t:
      (e, more) = ok
      %cut_show(t, rest, more) : {Some{R.Cut{h <> t, rest}} == R.Cut.put(Nat.read(Nat.show(h)), _) : Maybe<&2, R.Cut>}
      %e : {Some{R.Cut{h <> t, rest}} == R.Cut.put(_, Some{R.Cut{t, rest}}) : Maybe<&2, R.Cut>}
      {==}

# Rows
# ----

law param_entry:
  for +p: R.Param
  for ok: Laws.Fits.param(p)
  {Done{R.EParam{p}} == R.Row.entry(R.Param.row(p)) : R.Try(R.Entry)}

def param_entry(p, ok):
  match p:
    case R.Param{+n, R.Num{+x}}:
      %ok : {Done{R.EParam{R.Param{n, R.Num{x}}}} == R.Param.put(n, R.Value.num(["param", n, "num", F32.show(x)], _)) : R.Try(R.Entry)}
      {==}
    case R.Param{+n, R.Txt{+s}}:
      {==}

law metric_entry:
  for +m: R.Metric
  for ok: Laws.Fits.metric(m)
  {Done{R.EMetric{m}} == R.Row.entry(R.Metric.row(m)) : R.Try(R.Entry)}

def metric_entry(m, ok):
  match m:
    case R.Metric{+n, +s, +v}:
      (es, ev) = ok
      %es : {Done{R.EMetric{R.Metric{n, s, v}}} == R.Metric.put(["metric", n, Nat.show(s), F32.show(v)], n, _, F32.read(F32.show(v))) : R.Try(R.Entry)}
      %ev : {Done{R.EMetric{R.Metric{n, s, v}}} == R.Metric.put(["metric", n, Nat.show(s), F32.show(v)], n, Some{s}, _) : R.Try(R.Entry)}
      {==}

law item_entry:
  for +i: R.Item
  for ok: Laws.Fits.item(i)
  {Done{R.EItem{i}} == R.Row.entry(R.Item.row(i)) : R.Try(R.Entry)}

def item_entry(i, ok):
  match i:
    case R.Item{+n, T.Tensor{+shape, +data}}:
      (front, ed) = ok
      (el, es) = front
      %el : {Done{R.EItem{R.Item{n, T.Tensor{shape, data}}}} == R.Item.cut("tensor" <> n <> Nat.show(List.length(&2, Nat, shape)) <> R.Nats.show(shape, R.Nums.show(data)), n, _, R.Nats.show(shape, R.Nums.show(data))) : R.Try(R.Entry)}
      %cut_show(shape, R.Nums.show(data), es) : {Done{R.EItem{R.Item{n, T.Tensor{shape, data}}}} == R.Item.split("tensor" <> n <> Nat.show(List.length(&2, Nat, shape)) <> R.Nats.show(shape, R.Nums.show(data)), n, _) : R.Try(R.Entry)}
      %nums_read(data, ed) : {Done{R.EItem{R.Item{n, T.Tensor{shape, data}}}} == R.Item.data("tensor" <> n <> Nat.show(List.length(&2, Nat, shape)) <> R.Nats.show(shape, R.Nums.show(data)), n, shape, _) : R.Try(R.Entry)}
      {==}

# The body of a file
# ------------------

law items_body:
  for +xs: List<&2, R.Item>
  for ok: Laws.Fits.items(xs)
  {Done{R.Parts{Nil{}, Nil{}, xs}} == R.Body.of(R.Items.rows(xs, Nil{})) : R.Try(R.Parts)}

def items_body(xs, ok):
  match xs:
    case Nil{}:
      {==}
    case +h <> +t:
      (eh, et) = ok
      %items_body(t, et) : {Done{R.Parts{Nil{}, Nil{}, h <> t}} == R.Body.put(R.Row.entry(R.Item.row(h)), _) : R.Try(R.Parts)}
      %item_entry(h, eh) : {Done{R.Parts{Nil{}, Nil{}, h <> t}} == R.Body.put(_, Done{R.Parts{Nil{}, Nil{}, t}}) : R.Try(R.Parts)}
      {==}

law metrics_body:
  for +ms: List<&2, R.Metric>
  for +rest: C.Rows()
  for +xs: List<&2, R.Item>
  for ok: Laws.Fits.metrics(ms)
  for e: {Done{R.Parts{Nil{}, Nil{}, xs}} == R.Body.of(rest) : R.Try(R.Parts)}
  {Done{R.Parts{Nil{}, ms, xs}} == R.Body.of(R.Metrics.rows(ms, rest)) : R.Try(R.Parts)}

def metrics_body(ms, rest, xs, ok, e):
  match ms:
    case Nil{}:
      e
    case +h <> +t:
      (eh, et) = ok
      %metrics_body(t, rest, xs, et, e) : {Done{R.Parts{Nil{}, h <> t, xs}} == R.Body.put(R.Row.entry(R.Metric.row(h)), _) : R.Try(R.Parts)}
      %metric_entry(h, eh) : {Done{R.Parts{Nil{}, h <> t, xs}} == R.Body.put(_, Done{R.Parts{Nil{}, t, xs}}) : R.Try(R.Parts)}
      {==}

law params_body:
  for +ps: List<&2, R.Param>
  for +rest: C.Rows()
  for +ms: List<&2, R.Metric>
  for +xs: List<&2, R.Item>
  for ok: Laws.Fits.params(ps)
  for e: {Done{R.Parts{Nil{}, ms, xs}} == R.Body.of(rest) : R.Try(R.Parts)}
  {Done{R.Parts{ps, ms, xs}} == R.Body.of(R.Params.rows(ps, rest)) : R.Try(R.Parts)}

def params_body(ps, rest, ms, xs, ok, e):
  match ps:
    case Nil{}:
      e
    case +h <> +t:
      (eh, et) = ok
      %params_body(t, rest, ms, xs, et, e) : {Done{R.Parts{h <> t, ms, xs}} == R.Body.put(R.Row.entry(R.Param.row(h)), _) : R.Try(R.Parts)}
      %param_entry(h, eh) : {Done{R.Parts{h <> t, ms, xs}} == R.Body.put(_, Done{R.Parts{t, ms, xs}}) : R.Try(R.Parts)}
      {==}

# The run
# -------

law of_rows:
  for +run: R.Run
  for ok: Laws.Fits.run(run)
  {Done{run} == R.Run.of(R.Run.rows(run)) : R.Try(R.Run)}

def of_rows(run, ok):
  match run:
    case R.Run{+id, +name, +start, +ps, +ms, +xs}:
      (es, r1) = ok
      (eps, r2) = r1
      (ems, eis) = r2
      %es : {Done{R.Run{id, name, start, ps, ms, xs}} == R.Run.of.put(R.Run.head.put(True{}, id, name, _), R.Body.of(R.Params.rows(ps, R.Metrics.rows(ms, R.Items.rows(xs, Nil{}))))) : R.Try(R.Run)}
      %params_body(ps, R.Metrics.rows(ms, R.Items.rows(xs, Nil{})), ms, xs, eps, metrics_body(ms, R.Items.rows(xs, Nil{}), xs, ems, items_body(xs, eis))) : {Done{R.Run{id, name, start, ps, ms, xs}} == R.Run.of.put(Done{R.Head{id, name, start}}, _) : R.Try(R.Run)}
      {==}

def Laws.round_trip(run, ok):
  %Equal.sym(C.Rows(), C.Csv.decode(C.Csv.encode(R.Run.rows(run))), R.Run.rows(run), FrameLaws.round_trip(R.Run.rows(run))) : {R.Run.of(_) == Done{run} : R.Try(R.Run)}
  Equal.sym(R.Try(R.Run), Done{run}, R.Run.of(R.Run.rows(run)), of_rows(run, ok))

def Laws.series_count(xs, name, step):
  match xs:
    case Nil{}:
      {==}
    case h <> t:
      %Laws.series_count(t, name, 1n+step) : {1n+List.length(&2, R.Metric, R.Series.of(t, name, 1n+step)) == 1n+_ : Nat}
      {==}
