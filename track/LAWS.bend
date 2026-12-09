# The laws of the track package. bend track/PROOF.bend checks that each
# one holds.
#
# A run file holds each number as text: F32.show and Nat.show write it,
# F32.read and Nat.read read it. The checker does not compute these
# functions, so a law cannot state that a number comes back. The round
# trip takes it as a hypothesis: Fits.run(run) is the list of the facts
# "this number comes back from its text", one for each number of the run.
# check.bend tests the same facts at run time (Run.exact).

import Base
import ../tensor/tensor.bend as T
import ./run.bend as R

# The number x comes back from its text.
def Fits.num(x: F32) -> Type:
  {Some{x} == F32.read(F32.show(x)) : Maybe<&2, F32>}

def Fits.nat(n: Nat) -> Type:
  {Some{n} == Nat.read(Nat.show(n)) : Maybe<&2, Nat>}

def Fits.nums(xs: List<&2, F32>) -> Type:
  match xs:
    case Nil{}:
      Unit
    case h <> t:
      Fits.num(h) & Fits.nums(t)

def Fits.nats(xs: List<&2, Nat>) -> Type:
  match xs:
    case Nil{}:
      Unit
    case h <> t:
      Fits.nat(h) & Fits.nats(t)

def Fits.value(v: R.Value) -> Type:
  match v:
    case R.Num{x}:
      Fits.num(x)
    case R.Txt{s}:
      Unit

def Fits.param(p: R.Param) -> Type:
  match p:
    case R.Param{n, v}:
      Fits.value(v)

def Fits.params(ps: List<&2, R.Param>) -> Type:
  match ps:
    case Nil{}:
      Unit
    case h <> t:
      Fits.param(h) & Fits.params(t)

def Fits.metric(m: R.Metric) -> Type:
  match m:
    case R.Metric{n, s, v}:
      Fits.nat(s) & Fits.num(v)

def Fits.metrics(ms: List<&2, R.Metric>) -> Type:
  match ms:
    case Nil{}:
      Unit
    case h <> t:
      Fits.metric(h) & Fits.metrics(t)

def Fits.item(i: R.Item) -> Type:
  match i:
    case R.Item{n, T.Tensor{shape, data}}:
      (Fits.nat(List.length(&2, Nat, shape)) & Fits.nats(shape)) & Fits.nums(data)

def Fits.items(xs: List<&2, R.Item>) -> Type:
  match xs:
    case Nil{}:
      Unit
    case h <> t:
      Fits.item(h) & Fits.items(t)

# Each number of the run comes back from its text.
def Fits.run(r: R.Run) -> Type:
  match r:
    case R.Run{id, name, start, ps, ms, xs}:
      Fits.nat(start) & (Fits.params(ps) & (Fits.metrics(ms) & Fits.items(xs)))

# A run that is written and then read does not change, when each of its
# numbers comes back from its text. The text fields can hold any text:
# commas, quotes and line ends.
law round_trip:
  for +run: R.Run
  for ok: Fits.run(run)
  {R.Run.read(R.Run.write(run)) == Done{run} : R.Try(R.Run)}

# A series gives one metric for each value.
law series_count:
  for xs: List<&2, F32>
  for +name: String
  for +step: Nat
  {List.length(&2, R.Metric, R.Series.of(xs, name, step)) == List.length(&2, F32, xs) : Nat}
