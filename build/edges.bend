# Decisions on directed imports. A bad edge keeps a single diagnostic
# even if two aliases or equivalent relative paths name the same file.
import Base

def Names() -> Data:
  List<&2, String>

def has(xs: Names(), x: String) -> Bool:
  List.contains(~String, ~String.eq, xs, x)

def put(seen: Bool, name: String, names: Names()) -> Names():
  match seen:
    case True{}:
      names
    case False{}:
      name <> names

def add(+name: String, +names: Names()) -> Names():
  put(has(names, name), name, names)

def unique(names: Names()) -> Bool:
  match names:
    case Nil{}:
      True{}
    case h <> +t:
      Bool.and(Bool.not(has(t, h)), unique(t))

def package(path: String) -> String:
  Maybe.default(&2, String, List.head(&2, String, String.split(path, '/')), "")

type Edge is Data:
  Edge{src: String, dst: String, src_layer: Nat, dst_layer: Nat, problem: String}

def ordered(e: Edge) -> Bool:
  match e:
    case Edge{src, dst, a, b, problem}:
      Bool.or(String.eq(package(src), package(dst)), Nat.is_lt(b, a))

def valid(+e: Edge) -> Bool:
  match e:
    case Edge{src, dst, a, b, problem}:
      Bool.and(ordered(e), String.is_empty(problem))

def diagnostic(e: Edge) -> String:
  match e:
    case Edge{src, dst, a, b, +problem}:
      src ++ " -> " ++ dst ++ " (" ++
        Bool.pick(String, String.is_empty(problem), "layer violation", problem) ++ ")"

def emit(ok: Bool, line: String, rest: Names()) -> Names():
  match ok:
    case True{}:
      rest
    case False{}:
      add(line, rest)

def report(edges: List<&2, Edge>) -> Names():
  match edges:
    case Nil{}:
      Nil{}
    case +h <> t:
      emit(valid(h), diagnostic(h), report(t))

def all_valid(edges: List<&2, Edge>) -> Bool:
  match edges:
    case Nil{}:
      True{}
    case h <> t:
      Bool.and(valid(h), all_valid(t))
