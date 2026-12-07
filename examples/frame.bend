# %% [markdown]
# # Frames: load a CSV file
#
# The `frame` package reads a CSV file into a table with named columns.
# A column holds numbers when each of its fields is a number, and text
# when not.
#
# `Frame.load` reads the file in `IO`. A path that is not absolute starts
# at the directory where the notebook server runs. Start the server from
# the root of the repository to use `examples/iris.csv`.

# %%
import ../frame/frame.bend as Frame
import ../tensor/tensor.bend as Tensor

def summary(r: Frame.Try(Frame.Frame)) -> String:
  match r:
    case Fail{e}:
      "error: " ++ Frame.Error.show(e)
    case Done{+f}:
      Nat.show(Frame.Frame.count(f)) ++ " rows\ncolumns: " ++
        String.join(Frame.Frame.names(f), ", ")

def main() -> IO(Unit):
  do IO<Unit>:
    r : Frame.Try(Frame.Frame) <- Frame.Frame.load("examples/iris.csv")
    IO.print(summary(r))

# %% [markdown]
# ## The first rows
#
# `Frame.head` keeps the first rows of each column.

# %%
def first(r: Frame.Try(Frame.Frame)) -> Frame.Try(Frame.Frame):
  do Frame.Try<Frame.Frame>:
    f : Frame.Frame <- r
    return Frame.Frame.head(f, 5n)

def main() -> IO(Unit):
  do IO<Unit>:
    r : Frame.Try(Frame.Frame) <- Frame.Frame.load("examples/iris.csv")
    IO.print(Frame.Try.show(first(r)))

# %% [markdown]
# ## From columns to a tensor
#
# `Frame.select` keeps the columns with these names, in this order.
# `Frame.tensor` gives a matrix with one row for each row of the frame.
# `Frame.nums` keeps all the number columns.

# %%
def features(r: Frame.Try(Frame.Frame)) -> Frame.Try(Tensor.Tensor):
  do Frame.Try<Tensor.Tensor>:
    f : Frame.Frame <- r
    g : Frame.Frame <- Frame.Frame.select(f, ["petal length (cm)", "petal width (cm)"])
    Frame.Frame.tensor(Frame.Frame.head(g, 4n))

def show(r: Frame.Try(Tensor.Tensor)) -> String:
  match r:
    case Fail{e}:
      "error: " ++ Frame.Error.show(e)
    case Done{t}:
      Tensor.Tensor.show(t)

def main() -> IO(Unit):
  do IO<Unit>:
    r : Frame.Try(Frame.Frame) <- Frame.Frame.load("examples/iris.csv")
    IO.print(show(features(r)))

# %% [markdown]
# ## Class numbers
#
# `Frame.codes` gives a number to each class name of a text column, in
# the order of their first row. A classifier learns these numbers.

# %%
def codes(r: Frame.Try(Frame.Frame)) -> Frame.Try(Frame.Codes):
  do Frame.Try<Frame.Codes>:
    f : Frame.Frame <- r
    Frame.Frame.codes(f, "target")

def describe(r: Frame.Try(Frame.Codes)) -> String:
  match r:
    case Fail{e}:
      "error: " ++ Frame.Error.show(e)
    case Done{+c}:
      "classes: " ++ String.join(Frame.Codes.names(c), ", ") ++ "\nrows: " ++
        Nat.show(List.length(&2, U32, Frame.Codes.list(c)))

def main() -> IO(Unit):
  do IO<Unit>:
    r : Frame.Try(Frame.Frame) <- Frame.Frame.load("examples/iris.csv")
    IO.print(describe(codes(r)))

# %% [markdown]
# ## Errors
#
# A row with too few or too many fields gives an error with its line.
# `Frame.read` reads CSV text that is already in memory.

# %%
def main() -> IO(Unit):
  IO.print(Frame.Try.show(Frame.Frame.read("a,b\n1,2\n3\n")))
