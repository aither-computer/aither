# The effectful CSV reader. Proofs import the pure frame.bend instead.
import Base
import ./frame.bend as F

# The result of an effect that can fail.
def Res(-A: Type) -> Type:
  Result<&1, &1, U32 & String, A>

def Frame.load.text(+path: String, res: Res(String)) -> F.Try(F.Frame):
  match res:
    case Fail{e}:
      Fail{F.NoFile{path}}
    case Done{text}:
      F.Frame.read(text)

def Frame.load.read(+path: String, r: File & Res(String)) -> IO(F.Try(F.Frame)):
  (file, res) = r
  IO.bind(Unit, F.Try(F.Frame), File.close(file),
    u => IO.pure(F.Try(F.Frame), Frame.load.text(path, res)))

def Frame.load.open(+path: String, res: Res(File)) -> IO(F.Try(F.Frame)):
  match res:
    case Fail{e}:
      IO.pure(F.Try(F.Frame), Fail{F.NoFile{path}})
    case Done{file}:
      IO.bind(File & Res(String), F.Try(F.Frame), File.read(file, 268435456),
        r => Frame.load.read(path, r))

# The frame of a CSV file. A path that is not absolute starts at the
# directory where the program runs.
def Frame.load(+path: String) -> IO(F.Try(F.Frame)):
  IO.bind(Res(File), F.Try(F.Frame), File.open(path, "r"),
    res => Frame.load.open(path, res))
