# Read import targets and IO uses from a Bend module. A string can span
# lines. Only a quoted path immediately after import denotes a host effect.
import Base

type Source is Data:
  Source{imports: List<&2, String>, effect: Bool, pending: Bool}

def Source.word(src: Source, +word: String) -> Source:
  match src word:
    case s SNil{}:
      s
    case Source{paths, effect, True{}} _:
      Source{List.filter.put(String, word, paths, Bool.not(String.eq(word, "Base"))),
        effect, False{}}
    case Source{paths, effect, False{}} _:
      Source{paths, Bool.or(effect, Bool.or(String.eq(word, "IO"),
        String.starts_with(word, "IO."))), String.eq(word, "import")}

def Source.quoted(src: Source, path: String) -> Source:
  match src:
    case Source{paths, effect, True{}}:
      Source{path <> paths, True{}, False{}}
    case s:
      s

type Mode is Data:
  Code{}
  Comment{}
  Literal{mark: Char, escaped: Bool}

type Scan is Data:
  Scan{mode: Mode, rev: String, src: Source}

def delimiter(+c: Char) -> Bool:
  # Pair, sum and reusable types can touch IO. Keep path characters intact.
  Bool.or(Char.is_space(c), String.contains("()<>:,=[]{}&|+", Char.show(c)))

def code(+c: Char, +rev: String, +src: Source) -> Scan:
  Bool.pick(Unit -> Scan, Char.is_eq(c, '#'),
    u => Scan{Comment{}, "", Source.word(src, String.reverse(rev))},
    u => Bool.pick(Unit -> Scan, Bool.or(Char.is_eq(c, '"'), Char.is_eq(c, Char.from_u32(39))),
      v => Scan{Literal{c, False{}}, "", Source.word(src, String.reverse(rev))},
      v => Bool.pick(Unit -> Scan, delimiter(c),
        w => Scan{Code{}, "", Source.word(src, String.reverse(rev))},
        w => Scan{Code{}, SCon{c, rev}, src})(Unit{}))(Unit{}))(Unit{})

def step(scan: Scan, +c: Char) -> Scan:
  match scan:
    case Scan{Code{}, rev, src}:
      code(c, rev, src)
    case Scan{Comment{}, rev, src}:
      Scan{Bool.pick(Mode, Char.is_eq(c, '\n'), Code{}, Comment{}), "", src}
    case Scan{Literal{+mark, +escaped}, +rev, +src}:
      Bool.pick(Unit -> Scan, Bool.and(Char.is_eq(c, mark), Bool.not(escaped)),
        u => Scan{Code{}, "", Source.quoted(src, String.reverse(rev))},
        u => Scan{Literal{mark, Bool.and(Bool.not(escaped), Char.is_eq(c, Char.from_u32(92)))},
          SCon{c, rev}, src})(Unit{})

def finish(scan: Scan) -> Source:
  match scan:
    case Scan{Code{}, rev, src}:
      Source.word(src, String.reverse(rev))
    case Scan{mode, rev, src}:
      src

def scan(s: String, state: Scan) -> Source:
  match s:
    case SNil{}:
      finish(state)
    case SCon{c, t}:
      scan(t, step(state, c))

def read(s: String) -> Source:
  scan(s, Scan{Code{}, "", Source{Nil{}, False{}, False{}}})

# Resolve relative names with a stack of path components. An empty result
# is invalid, including any attempt to pop above the root.
def parts(xs: List<&2, String>, +stack: List<&2, String>) -> String:
  match xs:
    case Nil{}:
      String.join(List.reverse(&2, String, stack), "/")
    case +h <> +t:
      Bool.pick(Unit -> String, String.eq(h, ".."),
        u => Bool.pick(Unit -> String, List.is_empty(&2, String, stack),
          v => "", v => parts(t, List.tail(&2, String, stack)))(Unit{}),
        u => parts(t, List.filter.put(String, h, stack,
          Bool.not(Bool.or(String.eq(h, "."), String.is_empty(h))))))(Unit{})

def resolve(file: String, +target: String) -> String:
  Bool.pick(String, Bool.or(String.starts_with(target, "./"), String.starts_with(target, "../")),
    parts(String.split(target, '/'), List.tail(&2, String,
      List.reverse(&2, String, String.split(file, '/')))), "")

def targets(paths: List<&2, String>, +file: String) -> List<&2, String>:
  match paths:
    case Nil{}:
      Nil{}
    case +h <> t:
      +path = resolve(file, h)
      Bool.pick(String, String.is_empty(path), "invalid path " ++ h, path) <> targets(t, file)
