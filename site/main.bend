# Writes the files of aither.computer to site/dist.
#
#   mkdir -p site/dist && bend site/main.bend -o site/build && ./site/build
#
# Run it from the root of the repository.

import Base
import ./art.bend as A
import ./page.bend as P

def Res(-A: Type) -> Type:
  Result<&1, &1, U32 & String, A>

def Out.done(path: String, r: File & Res(Unit)) -> IO(Unit):
  (file, res) = r
  IO.bind(Unit, Unit, File.close(file), u => IO.print("wrote " ++ path))

def Out.open(path: String, text: String, res: Res(File)) -> IO(Unit):
  match res:
    case Fail{e}:
      IO.die(Unit, 1, "cannot write " ++ path ++ " (does site/dist exist?)")
    case Done{file}:
      IO.bind(File & Res(Unit), Unit, File.write(file, text), Out.done(path))

# Writes the text to a file.
def Out.write(+path: String, text: String) -> IO(Unit):
  IO.bind(Res(File), Unit, File.open(path, "w"), Out.open(path, text))

# Writes a page. The site is pure HTML with a style sheet: a page that
# holds a script stops the build.
def Out.page(+path: String, +html: String) -> IO(Unit):
  Bool.pick(Unit -> IO(Unit),
    Bool.or(String.contains(html, "<script"),
      Bool.or(String.contains(html, "javascript:"), String.contains(html, " onload="))),
    u => IO.die(Unit, 1, path ++ " holds a script. The site must be pure HTML."),
    u => Out.write(path, html))(Unit{})

def main() -> IO(Unit):
  do IO<Unit>:
    Out.page("site/dist/index.html", P.Page.html())
    Out.page("site/dist/404.html", P.Page.lost())
    Out.write("site/dist/favicon.svg", A.Art.mark())
    Out.write("site/dist/_headers", P.Page.headers())
    Out.write("site/dist/robots.txt", P.Page.robots())
