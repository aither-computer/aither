# Pure graph operations. Nodes are files, including the imported native
# leaves. Two binaries in one layer can have very different import trees.
import Base
import ./edges.bend as E
import ./registry.bend as R
import ./source.bend as S

type Module is Data:
  Module{path: String, targets: E.Names(), effect: Bool}

def Modules() -> Data:
  List<&2, Module>

def module_of(+path: String, src: S.Source) -> Module:
  match src:
    case S.Source{targets, effect, pending}:
      Module{path, S.targets(targets, path), effect}

def get(ms: Modules(), +path: String) -> Module:
  match ms:
    case Nil{}:
      Module{path, Nil{}, False{}}
    case Module{+p, targets, effect} <> t:
      Bool.pick(Unit -> Module, String.eq(p, path),
        u => Module{p, targets, effect}, u => get(t, path))(Unit{})

def next(m: Module) -> E.Names():
  match m:
    case Module{path, targets, effect}:
      targets

def effect(m: Module) -> Bool:
  match m:
    case Module{path, targets, io}:
      io

def count(ms: Modules()) -> Nat:
  match ms:
    case Nil{}:
      0n
    case Module{path, targets, effect} <> t:
      Nat.add(List.length(&2, String, targets), count(t))

# Each file's outgoing edges are enqueued only on the first visit.
# There are at most |roots| + |edges| pops, including duplicate paths.
def walk(fuel: Nat, todo: E.Names(), +seen: E.Names(), +ms: Modules()) -> E.Names():
  match fuel todo:
    case 1n+ +f +h <> +t:
      Bool.pick(Unit -> E.Names(), E.has(seen, h),
        u => walk(f, t, seen, ms),
        u => walk(f, List.append(&2, String, next(get(ms, h)), t), h <> seen, ms))(Unit{})
    case _ _:
      seen

def closure(+ms: Modules(), +roots: E.Names()) -> E.Names():
  walk(Nat.add(count(ms), List.length(&2, String, roots)), roots, Nil{}, ms)

type Graph is Data:
  Graph{files: E.Names(), layers: R.Layers(), modules: Modules(), proofs: E.Names()}

def graph(+files: E.Names(), rows: R.Layers(), +ms: Modules()) -> Graph:
  Graph{files, rows, ms, closure(ms, List.filter(~String, ~(x => R.proof(x)), files))}

def native(+path: String) -> Bool:
  Bool.and(R.managed(path),
    Bool.or(String.ends_with(path, ".c"), String.ends_with(path, ".js")))

# If an edge violates several rules, give the most specific reason once.
def problem(g: Graph, +src: String, +dst: String) -> String:
  match g:
    case Graph{files, +layers, +ms, proofs}:
      +ok = Bool.and(E.has(files, dst), Bool.or(R.source(dst), native(dst)))
      +impure = Bool.and(E.has(proofs, src), effect(get(ms, dst)))
      +unknown = Bool.or(Nat.is_eq(R.level(layers, src), 0n), Nat.is_eq(R.level(layers, dst), 0n))
      Bool.pick(String, Bool.not(ok), "missing or outside repository packages",
        Bool.pick(String, unknown, "unknown package",
          Bool.pick(String, impure, "effect under PROOF.bend",
            Bool.pick(String, E.has(closure(ms, [dst]), src), "cycle", ""))))

def edge(+g: Graph, +src: String, +dst: String) -> E.Edge:
  match g:
    case Graph{files, +layers, ms, proofs}:
      E.Edge{src, dst, R.level(layers, src), R.level(layers, dst), problem(g, src, dst)}

def outgoing(targets: E.Names(), +src: String, +g: Graph) -> List<&2, E.Edge>:
  match targets:
    case Nil{}:
      Nil{}
    case h <> t:
      edge(g, src, h) <> outgoing(t, src, g)

def edges(ms: Modules(), +g: Graph) -> List<&2, E.Edge>:
  match ms:
    case Nil{}:
      Nil{}
    case Module{path, targets, effect} <> t:
      List.append(&2, E.Edge, outgoing(targets, path, g), edges(t, g))

def direct(ms: Modules()) -> E.Names():
  match ms:
    case Nil{}:
      Nil{}
    case Module{+path, targets, effect} <> t:
      List.filter.put(String, path ++ " (proof contains an effect)", direct(t),
        Bool.and(R.proof(path), effect))

def diagnostics(+g: Graph) -> E.Names():
  match g:
    case Graph{files, +layers, +ms, proofs}:
      List.concat(&2, String, [R.conflicts(layers), R.missing(files, layers),
        direct(ms), E.report(edges(ms, g))])

def trim(lines: E.Names()) -> E.Names():
  match lines:
    case Nil{}:
      Nil{}
    case h <> t:
      +name = String.trim(h)
      List.filter.put(String, name, trim(t), Bool.not(String.is_empty(name)))

def sorted(names: E.Names()) -> E.Names():
  List.sort(~String, ~String.is_le, names)

def same(a: E.Names(), b: E.Names()) -> Bool:
  match a b:
    case Nil{} Nil{}:
      True{}
    case h <> t k <> r:
      Bool.and(String.eq(h, k), same(t, r))
    case _ _:
      False{}

def manifest(ms: Modules(), main: String, +path: String, text: String) -> E.Names():
  +want = sorted(R.packages(closure(ms, [main])))
  +got = sorted(trim(String.split(text, '\n')))
  E.emit(same(want, got), path ++ " expected [" ++ String.join(want, ", ") ++
    "], found [" ++ String.join(got, ", ") ++ "]", Nil{})
