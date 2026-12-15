# Build with bend build/main.bend -o imports, then git ls-files -z | ./imports
import Base
import ./source.bend as S
import ./edges.bend as E
import ./registry.bend as R
import ./graph.bend as G

def chunk(r: File & Result<&1, &1, U32 & String, String>, acc: E.Names(),
    more: File -> E.Names() -> IO(String)) -> IO(String):
  match r:
    case (file, Fail{(code, message)}):
      IO.bind(Unit, String, File.close(file), u => IO.die(String, code, message))
    case (file, Done{SNil{}}):
      IO.bind(Unit, String, File.close(file),
        u => IO.pure(String, String.join(List.reverse(&2, String, acc), "")))
    case (file, Done{part}):
      more(file, part <> acc)

# A pipe may return less than requested before EOF.
def read(fuel: Nat, file: File, acc: E.Names()) -> IO(String):
  match fuel:
    case 0n:
      IO.bind(Unit, String, File.close(file),
        u => IO.die(String, 1, "import check exceeded the file read limit"))
    case 1n+f:
      IO.bind(File & Result<&1, &1, U32 & String, String>, String, File.read(file, 65536),
        r => chunk(r, acc, x => xs => read(f, x, xs)))

def contents(path: String) -> IO(String):
  do IO<String>:
    file : File <- IO.try(File, File.open(path, "r"))
    read(65536n, file, Nil{})

def modules(paths: E.Names(), acc: G.Modules()) -> IO(G.Modules()):
  match paths:
    case Nil{}:
      IO.pure(G.Modules(), acc)
    case +h <> t:
      do IO<G.Modules()>:
        text : String <- contents(h)
        modules(t, G.module_of(h, S.read(text)) <> acc)

def directory(path: String) -> String:
  String.join(List.reverse(&2, String, List.tail(&2, String,
    List.reverse(&2, String, String.split(path, '/')))), "/")

def binary(+path: String) -> Bool:
  Bool.and(R.source(path), String.ends_with(path, "/main.bend"))

def check_one(has_file: Bool, +path: String, main: String, ms: G.Modules()) -> IO(E.Names()):
  match has_file:
    case False{}:
      IO.pure(E.Names(), [path ++ " missing for " ++ main])
    case True{}:
      do IO<E.Names()>:
        text : String <- contents(path)
        return G.manifest(ms, main, path, text)

def manifests(mains: E.Names(), +files: E.Names(), +ms: G.Modules()) -> IO(E.Names()):
  match mains:
    case Nil{}:
      IO.pure(E.Names(), Nil{})
    case +h <> t:
      +path = directory(h) ++ "/PACKAGES"
      do IO<E.Names()>:
        problems : E.Names() <- check_one(E.has(files, path), path, h, ms)
        rest : E.Names() <- manifests(t, files, ms)
        return List.append(&2, String, problems, rest)

def orphaned(paths: E.Names(), +mains: E.Names()) -> E.Names():
  match paths:
    case Nil{}:
      Nil{}
    case +h <> t:
      E.emit(E.has(mains, directory(h) ++ "/main.bend"), h ++ " has no main.bend",
        orphaned(t, mains))

def result(errors: E.Names()) -> IO(Unit):
  match errors:
    case Nil{}:
      IO.print("ok    import layers and binary packages")
    case h <> t:
      do IO<Unit>:
        IO.print(String.join(h <> t, "\n"))
        IO.exit(1)

def check(ready: Bool, +files: E.Names()) -> IO(Unit):
  match ready:
    case False{}:
      IO.die(Unit, 1, "expected git ls-files -z including docs/repository.md")
    case True{}:
      do IO<Unit>:
        text : String <- contents("docs/repository.md")
        +ms : G.Modules() <- modules(List.filter(~String, ~(x => R.source(x)), files), Nil{})
        +mains : E.Names() = List.filter(~String, ~(x => binary(x)), files)
        bad : E.Names() <- manifests(mains, files, ms)
        stale : E.Names() = orphaned(List.filter(~String, ~(x => R.manifest(x)), files), mains)
        result(List.concat(&2, String, [G.diagnostics(G.graph(files, R.parse(text), ms)), bad, stale]))

def main() -> IO(Unit):
  do IO<Unit>:
    +input : String <- contents("/dev/stdin")
    +files : E.Names() = String.split(input, Char.from_u32(0))
    check(Bool.and(String.ends_with(input, Char.show(Char.from_u32(0))),
      E.has(files, "docs/repository.md")), files)
