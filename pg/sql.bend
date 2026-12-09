# Runs SQL on a PostgreSQL and prints each table as CSV.
#
#   PGPASSWORD=secret bend pg/sql.bend -- 127.0.0.1 5432 aither aither "select 1 as one"
#
# The arguments: host, port, user, database, SQL. The password comes from
# PGPASSWORD (empty for trust). NULL prints as an empty field.

import Base
import ../frame/csv.bend as Csv
import ./pg.bend as P

def Args.data(xs: List<String>) -> List<&2, String>:
  match xs:
    case Nil{}:
      Nil{}
    case h <> t:
      h <> Args.data(t)

def Args.at(+args: List<&2, String>, n: Nat, default: String) -> String:
  Maybe.default(&2, String, List.get(&2, String, args, 1n+n), default)

def header(cs: List<&2, P.Column>) -> List<&2, String>:
  match cs:
    case Nil{}:
      Nil{}
    case P.Column{name, kind} <> t:
      name <> header(t)

def row(vs: List<&2, Maybe<&2, String>>) -> List<&2, String>:
  match vs:
    case Nil{}:
      Nil{}
    case v <> t:
      Maybe.default(&2, String, v, "") <> row(t)

def rows(rs: List<&2, List<&2, Maybe<&2, String>>>) -> List<&2, List<&2, String>>:
  match rs:
    case Nil{}:
      Nil{}
    case r <> t:
      row(r) <> rows(t)

# A table with columns prints as CSV; a command prints its tag.
def table(t: P.Table) -> String:
  match t:
    case P.Table{+columns, rs, tag}:
      Bool.pick(String, Nat.is_eq(List.length(&2, P.Column, columns), 0n), tag,
        Csv.Csv.encode(header(columns) <> rows(rs)))

def tables(ts: List<&2, P.Table>) -> String:
  match ts:
    case Nil{}:
      ""
    case t <> rest:
      table(t) ++ "\n" ++ tables(rest)

def show(r: P.Rows()) -> String:
  match r:
    case Fail{e}:
      "error: " ++ P.Error.show(e) ++ "\n"
    case Done{ts}:
      tables(ts)

def done(r: P.Conn & P.Rows()) -> IO(Unit):
  P.Pg.with(P.Rows(), Unit, r, c => res =>
    IO.bind(Unit, Unit, P.Pg.close(c), u => IO.write(show(res))))

def go(+sql: String, r: P.Try(P.Conn)) -> IO(Unit):
  match r:
    case Fail{e}:
      IO.print("error: " ++ P.Error.show(e))
    case Done{conn}:
      IO.bind(P.Conn & P.Rows(), Unit, P.Pg.query(conn, sql), done)

def password(r: Result<&1, &1, U32 & String, String>) -> String:
  match r:
    case Fail{e}:
      ""
    case Done{s}:
      s

def main() -> IO(Unit):
  do IO<Unit>:
    raw : List<String> <- IO.args()
    +args : List<&2, String> = Args.data(raw)
    pw : Result<&1, &1, U32 & String, String> <- IO.get_env("PGPASSWORD")
    +cfg : P.Config = P.Config{Args.at(args, 0n, "127.0.0.1"),
      Maybe.default(&2, U32, U32.read(Args.at(args, 1n, "5432")), 5432),
      Args.at(args, 2n, "postgres"), password(pw), Args.at(args, 3n, "postgres")}
    c : P.Try(P.Conn) <- P.Pg.connect(cfg)
    go(Args.at(args, 4n, "select version()"), c)
