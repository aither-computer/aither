# %% [markdown]
# # Iris, from start to end
#
# This notebook goes from a CSV file to a model that answers over HTTP:
# load the data, split it, train a classifier, measure it, record the
# run, and serve the recorded model.
#
# Press **Run all**: the cells run from the top, one after the other.
# A path in a cell starts at the directory of this notebook, so
# `iris.csv` is the file beside it.

# %%
import ../frame/frame.bend as F
import ../frame/file.bend as Files
import ../frame/learn.bend as Adapt
import ../learn/learn.bend as L
import ../track/run.bend as R
import ../track/track.bend as K
import ../serve/server.bend as S
import ../http/client.bend as C

def data() -> IO(F.Try(F.Frame)):
  Files.Frame.load("iris.csv")

def main() -> IO(Unit):
  do IO<Unit>:
    r : F.Try(F.Frame) <- data()
    IO.print(F.Try.show(F.Try.bind(F.Frame, F.Frame, r, f => Done{F.Frame.head(f, 5n)})))

# %% [markdown]
# ## Train and test rows
#
# The four measurements of each flower are its features; the column
# `target` is its class. 30 rows are kept apart to test the model. The
# seed fixes the split, so each run gives the same rows.

# %%
def examples(r: F.Try(F.Frame)) -> L.Try(List<&2, L.Example>):
  match r:
    case Fail{e}:
      Fail{L.Table{F.Error.show(e)}}
    case Done{+f}:
      Adapt.Data.frame(f, "target")

def split(r: F.Try(F.Frame)) -> L.Try(L.Split):
  L.Try.bind(List<&2, L.Example>, L.Split, examples(r), xs => Done{L.Split.of(xs, 30n, 7)})

# The text of a result, or its error.
def text(r: L.Try(String)) -> String:
  match r:
    case Fail{e}:
      "error: " ++ L.Error.show(e)
    case Done{s}:
      s

def sizes(r: L.Try(L.Split)) -> String:
  match r:
    case Fail{e}:
      "error: " ++ L.Error.show(e)
    case Done{+s}:
      Nat.show(List.length(&2, L.Example, L.Split.train(s))) ++ " rows to train, " ++
        Nat.show(List.length(&2, L.Example, L.Split.test(s))) ++ " rows to test"

def main() -> IO(Unit):
  do IO<Unit>:
    r : F.Try(F.Frame) <- data()
    IO.print(sizes(split(r)))

# %% [markdown]
# ## Train
#
# A softmax classifier, trained by gradient descent for 300 steps. The
# loss falls as the model learns.

# %%
def config() -> L.Config:
  L.Config{3n, 300n, 0.1}

def fit(r: L.Try(L.Split)) -> L.Try(L.Fit):
  L.Try.bind(L.Split, L.Fit, r, s => L.Model.fit(config(), L.Split.train(s)))

# The loss at every 50th step.
def losses(xs: List<&2, F32>, +step: Nat) -> String:
  match xs:
    case Nil{}:
      ""
    case +h <> t:
      Bool.pick(String, Nat.is_eq(Nat.mod(step, 50n), 0n),
        "step " ++ Nat.show(step) ++ ": loss " ++ F32.show(h) ++ "\n", "") ++
        losses(t, 1n+step)

def main() -> IO(Unit):
  do IO<Unit>:
    r : F.Try(F.Frame) <- data()
    IO.write(text(L.Try.bind(L.Fit, String, fit(split(r)), f => Done{losses(L.Fit.losses(f), 0n)})))

# %% [markdown]
# ## Accuracy
#
# The part of the 30 test rows that the model puts in their true class.
# The model never saw these rows.

# %%
def accuracy(r: L.Try(L.Split)) -> L.Try(F32):
  match r:
    case Fail{e}:
      Fail{e}
    case Done{+s}:
      L.Try.bind(L.Fit, F32, fit(Done{s}), f => L.Model.accuracy(L.Fit.model(f), L.Split.test(s)))

def main() -> IO(Unit):
  do IO<Unit>:
    r : F.Try(F.Frame) <- data()
    IO.print(text(L.Try.bind(F32, String, accuracy(split(r)),
      a => Done{"accuracy on the test rows: " ++ F32.show(a)})))

# %% [markdown]
# ## Record the run
#
# `track` writes the run to `runs/`: the settings, the loss of each
# step, the accuracy, the names of the classes and the model. A person
# can read the file, and the next cell loads the model from it.

# %%
def codes(r: F.Try(F.Codes)) -> List<&2, String>:
  match r:
    case Fail{e}:
      Nil{}
    case Done{c}:
      F.Codes.names(c)

# The class names, in the order of the class numbers.
def names(r: F.Try(F.Frame)) -> List<&2, String>:
  match r:
    case Fail{e}:
      Nil{}
    case Done{+f}:
      codes(F.Frame.codes(f, "target"))

def record(run: R.Run, +names: List<&2, String>, +s: L.Split) -> L.Try(R.Run):
  do L.Try<R.Run>:
    +f : L.Fit <- fit(Done{s})
    acc : F32 <- L.Model.accuracy(L.Fit.model(f), L.Split.test(s))
    return R.Run.metric(R.Run.classes(K.Track.fit(run, config(), f), names), "accuracy", 300n, acc)

def recorded(run: R.Run, r: F.Try(F.Frame)) -> L.Try(R.Run):
  match r:
    case Fail{e}:
      Fail{L.Table{F.Error.show(e)}}
    case Done{+f}:
      L.Try.bind(L.Split, R.Run, split(Done{f}), s => record(run, names(Done{f}), s))

def saved(r: R.Try(Unit), +id: String) -> String:
  match r:
    case Fail{e}:
      "error: " ++ R.Error.show(e)
    case Done{u}:
      "saved the run " ++ id ++ " to runs/"

def save(r: L.Try(R.Run)) -> IO(Unit):
  match r:
    case Fail{e}:
      IO.print("error: " ++ L.Error.show(e))
    case Done{+run}:
      do IO<Unit>:
        s : R.Try(Unit) <- K.Track.save("runs", run)
        IO.print(saved(s, R.Run.id(run)))
        list : String <- K.Track.list("runs")
        IO.print(list)

def main() -> IO(Unit):
  do IO<Unit>:
    r : F.Try(F.Frame) <- data()
    run : R.Run <- K.Track.start("iris notebook")
    save(recorded(run, r))

# %% [markdown]
# ## Serve the model
#
# The cell loads the last run of `runs/`, starts the model server of
# `serve` on a free port, and sends it the measurements of two flowers.
# The server answers with the class name and the probability of each
# class. The same server runs alone as `aither-serve --runs runs`.

# %%
def port(r: Result<&1, &1, U32 & String, U32>) -> U32:
  match r:
    case Fail{e}:
      20000
    case Done{n}:
      (20000 + (n % 10000) : U32)

def answer(r: C.Try(C.Reply)) -> String:
  match r:
    case Fail{e}:
      "error: " ++ e
    case Done{+reply}:
      C.Reply.status(reply) ++ "\n" ++ C.Reply.body(reply)

def ask(r: R.Try(S.Config)) -> IO(Unit):
  match r:
    case Fail{e}:
      IO.print("error: " ++ R.Error.show(e) ++ " (run the cell above first)")
    case Done{+cfg}:
      do IO<Unit>:
        reply : C.Try(C.Reply) <- S.Serve.ask(cfg, "5.1,3.5,1.4,0.2\n6.7,3.0,5.2,2.3\n")
        IO.print(answer(reply))

def main() -> IO(Unit):
  do IO<Unit>:
    n : Result<&1, &1, U32 & String, U32> <- IO.random_u32()
    cfg : R.Try(S.Config) <- S.Serve.load("runs", "", port(n))
    ask(cfg)
