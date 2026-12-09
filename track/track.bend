# Track: records of experiments in a directory.
#
# Each run is a file <dir>/<id>.run (run.bend has the format). The file
# <dir>/index lists the ids of the runs, one on each line, in the order of
# their first save: Base has no list of a directory.
#
#   do IO<Unit>:
#     run : R.Run <- Track.start("iris")
#     saved : R.Try(Unit) <- Track.save("runs", Track.fit(run, cfg, fit))
#
# Track.fit records a fit of learn: its settings, the loss of each step and
# its model. Track.model gives the model of a run back.

import Base
import ../learn/learn.bend as L
import ../tensor/tensor.bend as T
import ./run.bend as R

def Res(-A: Type) -> Type:
  Result<&1, &1, U32 & String, A>

# Files
# -----

def Fs.read.pick(res: Res(String)) -> Maybe<&2, String>:
  match res:
    case Fail{e}:
      None{}
    case Done{text}:
      Some{text}

def Fs.read.text(r: File & Res(String)) -> IO(Maybe<&2, String>):
  (file, res) = r
  IO.bind(Unit, Maybe<&2, String>, File.close(file),
    u => IO.pure(Maybe<&2, String>, Fs.read.pick(res)))

def Fs.read.open(res: Res(File)) -> IO(Maybe<&2, String>):
  match res:
    case Fail{e}:
      IO.pure(Maybe<&2, String>, None{})
    case Done{file}:
      IO.bind(File & Res(String), Maybe<&2, String>,
        File.read(file, 268435456), Fs.read.text)

# The text of a file. None when the file cannot be read.
def Fs.read(path: String) -> IO(Maybe<&2, String>):
  IO.bind(Res(File), Maybe<&2, String>, File.open(path, "r"), Fs.read.open)

def Fs.write.pick(res: Res(Unit)) -> Bool:
  match res:
    case Fail{e}:
      False{}
    case Done{u}:
      True{}

def Fs.write.done(r: File & Res(Unit)) -> IO(Bool):
  (file, res) = r
  IO.bind(Unit, Bool, File.close(file),
    u => IO.pure(Bool, Fs.write.pick(res)))

def Fs.write.open(text: String, res: Res(File)) -> IO(Bool):
  match res:
    case Fail{e}:
      IO.pure(Bool, False{})
    case Done{file}:
      IO.bind(File & Res(Unit), Bool, File.write(file, text), Fs.write.done)

# Writes the text to a file. False when the file cannot be written.
def Fs.write(path: String, text: String) -> IO(Bool):
  IO.bind(Res(File), Bool, File.open(path, "w"), Fs.write.open(text))

# Makes the directory and its parents. Base has no effect for it.
def Fs.mkdir(dir: String) -> IO(Unit):
  IO.bind(Res(U32 & (String & String)), Unit,
    Process.run("mkdir", ["-p", dir], "", 4096, 10000),
    r => IO.pure(Unit, Unit{}))

# The index
# ---------

def Index.lines(xs: List<&2, String>) -> List<&2, String>:
  match xs:
    case Nil{}:
      Nil{}
    case h <> +t:
      +s = String.trim(h)
      Bool.pick(Unit -> List<&2, String>, String.is_empty(s),
        u => Index.lines(t),
        u => s <> Index.lines(t))(Unit{})

# The ids of an index text.
def Index.read(text: String) -> List<&2, String>:
  Index.lines(String.lines(text))

def Index.has(ids: List<&2, String>, +id: String) -> Bool:
  match ids:
    case Nil{}:
      False{}
    case h <> t:
      Bool.or(String.eq(h, id), Index.has(t, id))

# The ids with id at the end, when it is not there yet.
def Index.add(+ids: List<&2, String>, +id: String) -> List<&2, String>:
  Bool.pick(List<&2, String>, Index.has(ids, id), ids,
    List.append(&2, String, ids, [id]))

def Index.text(ids: List<&2, String>) -> String:
  String.join(ids, "\n") ++ "\n"

# Runs in a directory
# -------------------

def Track.path(dir: String, id: String) -> String:
  dir ++ "/" ++ id ++ ".run"

def Track.index(dir: String) -> String:
  dir ++ "/index"

def Clock.secs(r: Res(U32 & (String & String))) -> Nat:
  match r:
    case Fail{e}:
      0n
    case Done{(status, (out, err))}:
      Maybe.default(&2, Nat, Nat.read(String.trim(out)), 0n)

def Clock.word(r: Res(U32)) -> String:
  match r:
    case Fail{e}:
      "0"
    case Done{n}:
      U32.show(n)

# A new run. Its start is the time of now in seconds since 1970-01-01 UTC
# (IO.now counts from the start of the program, so the time comes from
# date). Its id is the start and a random number, so two runs of the same
# second have two ids.
def Track.start(name: String) -> IO(R.Run):
  do IO<R.Run>:
    d : Res(U32 & (String & String)) <- Process.run("date", ["-u", "+%s"], "", 4096, 10000)
    r : Res(U32) <- IO.random_u32()
    +secs : Nat = Clock.secs(d)
    return R.Run.new(Nat.show(secs) ++ "-" ++ Clock.word(r), name, secs)

def Track.saved(+path: String, file: Bool, index: Bool) -> R.Try(Unit):
  match file index:
    case True{} True{}:
      Done{Unit{}}
    case False{} _:
      Fail{R.NoWrite{path}}
    case True{} False{}:
      Fail{R.NoWrite{path}}

# Writes the run to <dir>/<id>.run, and its id to the index.
def Track.save(+dir: String, +run: R.Run) -> IO(R.Try(Unit)):
  do IO<R.Try(Unit)>:
    Fs.mkdir(dir)
    +path : String = Track.path(dir, R.Run.id(run))
    file : Bool <- Fs.write(path, R.Run.write(run))
    old : Maybe<&2, String> <- Fs.read(Track.index(dir))
    index : Bool <- Fs.write(Track.index(dir), Index.text(Index.add(
      Index.read(Maybe.default(&2, String, old, "")), R.Run.id(run))))
    return Track.saved(path, file, index)

def Track.loaded(+path: String, text: Maybe<&2, String>) -> R.Try(R.Run):
  match text:
    case None{}:
      Fail{R.NoFile{path}}
    case Some{t}:
      R.Run.read(t)

# The run with this id.
def Track.load(dir: String, id: String) -> IO(R.Try(R.Run)):
  +path = Track.path(dir, id)
  IO.bind(Maybe<&2, String>, R.Try(R.Run), Fs.read(path),
    text => IO.pure(R.Try(R.Run), Track.loaded(path, text)))

# The ids of the runs, in the order of their first save.
def Track.ids(dir: String) -> IO(List<&2, String>):
  IO.bind(Maybe<&2, String>, List<&2, String>, Fs.read(Track.index(dir)),
    text => IO.pure(List<&2, String>,
      Index.read(Maybe.default(&2, String, text, ""))))

# A line for a run: its id, its name and its last metrics.
def Track.line(+id: String, r: R.Try(R.Run)) -> String:
  match r:
    case Fail{e}:
      id ++ "  error: " ++ R.Error.show(e)
    case Done{+run}:
      id ++ "  " ++ R.Run.name(run) ++ "  " ++
        String.join(R.Metrics.show(R.Run.lasts(run)), ", ")

def Track.lines(+dir: String, ids: List<&2, String>) -> IO(List<&2, String>):
  match ids:
    case Nil{}:
      IO.pure(List<&2, String>, Nil{})
    case +h <> t:
      do IO<List<&2, String>>:
        r : R.Try(R.Run) <- Track.load(dir, h)
        rest : List<&2, String> <- Track.lines(dir, t)
        return Track.line(h, r) <> rest

# The runs of the directory, one line each, with their last metrics.
def Track.list(+dir: String) -> IO(String):
  do IO<String>:
    ids : List<&2, String> <- Track.ids(dir)
    lines : List<&2, String> <- Track.lines(dir, ids)
    return String.join(lines, "\n")

# Models of learn
# ---------------

# The run with the settings of a fit, the loss of each step, and the
# model: the tensors "w" and "b".
def Track.fit(run: R.Run, cfg: L.Config, fit: L.Fit) -> R.Run:
  match cfg fit:
    case L.Config{classes, steps, rate} L.Fit{+model, losses}:
      R.Run.tensor(R.Run.tensor(R.Run.series(R.Run.num(R.Run.num(R.Run.num(run,
        "classes", F32.from_nat(classes)), "steps", F32.from_nat(steps)),
        "rate", rate), "loss", losses),
        "w", L.Model.w(model)), "b", L.Model.b(model))

def Track.valid.of(r: T.Try(T.Tensor)) -> R.Try(T.Tensor):
  match r:
    case Fail{e}:
      Fail{R.Shape{T.Error.show(e)}}
    case Done{t}:
      Done{t}

def Track.valid(t: T.Tensor) -> R.Try(T.Tensor):
  match t:
    case T.Tensor{shape, data}:
      Track.valid.of(T.Tensor.new(shape, data))

# A tensor of the run whose data fits its shape.
def Track.tensor(+run: R.Run, name: String) -> R.Try(T.Tensor):
  do R.Try<T.Tensor>:
    t : T.Tensor <- R.Run.item(run, name)
    Track.valid(t)

# The model of learn that the run holds.
def Track.model(+run: R.Run) -> R.Try(L.Model):
  do R.Try<L.Model>:
    w : T.Tensor <- Track.tensor(run, "w")
    b : T.Tensor <- Track.tensor(run, "b")
    return L.Model{w, b}
