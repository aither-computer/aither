# The numeric rows in docs/repository.md are the only layer registry.
import Base
import ./edges.bend as E

type Layer is Data:
  Layer{name: String, level: Nat}

def Layers() -> Data:
  List<&2, Layer>

def row(cells: E.Names(), rest: Layers()) -> Layers():
  match cells:
    case SNil{} <> n <> name <> tail:
      Layer{String.trim(name), Maybe.default(&2, Nat, Nat.read(String.trim(n)), 0n)} <> rest
    case _:
      rest

def table(lines: E.Names()) -> Layers():
  match lines:
    case Nil{}:
      Nil{}
    case h <> t:
      row(String.split(h, '|'), table(t))

def registered(l: Layer) -> Bool:
  match l:
    case Layer{name, +n}:
      Bool.and(Nat.is_gt(n, 0n), Nat.is_lt(n, 1000n))

def parse(text: String) -> Layers():
  List.filter(~Layer, ~registered, table(String.split(text, '\n')))

def lookup(layers: Layers(), +key: String) -> Nat:
  match layers:
    case Nil{}:
      0n
    case Layer{name, n} <> t:
      Bool.pick(Unit -> Nat, String.eq(name, key), u => n, u => lookup(t, key))(Unit{})

def conflicts(rows: Layers()) -> E.Names():
  match rows:
    case Nil{}:
      Nil{}
    case Layer{+name, level} <> +t:
      List.filter.put(String, "duplicate layer for " ++ name, conflicts(t),
        Nat.is_gt(lookup(t, name), 0n))

def root(+path: String) -> Bool:
  Bool.or(String.eq(path, "PROOF.bend"), String.eq(path, "check.bend"))

def level(rows: Layers(), +path: String) -> Nat:
  Bool.pick(Nat, root(path), 1000n, lookup(rows, E.package(path)))

def managed(path: String) -> Bool:
  Bool.not(E.has(["docs", "research", "examples"], E.package(path)))

def source(+path: String) -> Bool:
  Bool.and(managed(path), String.ends_with(path, ".bend"))

def manifest(+path: String) -> Bool:
  Bool.and(managed(path), String.ends_with(path, "/PACKAGES"))

def proof(+path: String) -> Bool:
  Bool.or(String.eq(path, "PROOF.bend"), String.ends_with(path, "/PROOF.bend"))

def packages(paths: E.Names()) -> E.Names():
  match paths:
    case Nil{}:
      Nil{}
    case h <> t:
      E.add(E.package(h), packages(t))

def missing(paths: E.Names(), +rows: Layers()) -> E.Names():
  match paths:
    case Nil{}:
      Nil{}
    case +h <> t:
      +required = Bool.or(source(h), String.ends_with(h, "/VERSION"))
      E.emit(Bool.or(Bool.not(required), Nat.is_gt(level(rows, h), 0n)),
        "no layer for " ++ E.package(h) ++ " in docs/repository.md", missing(t, rows))
