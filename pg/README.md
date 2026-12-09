# pg

A PostgreSQL client in Bend: the protocol version 3, the login (trust, a
password in clear, SCRAM-SHA-256), queries and statements with
parameters. It is the first connector of aither. The `meta` package
(AIT-585) uses it for the metadata of a cluster, and the server of `pgb`
(AIT-586) will reuse its codec. The package imports Base, `crypto` and
`frame`.

```bash
PGPASSWORD=secret bend pg/sql.bend -- 127.0.0.1 5432 aither aither \
  "select id, name, score from pg_check order by id; select count(*) as n from pg_check"
```

```text
"id","name","score"
"1","ünïcode, ""quoted"", 'single'","2.5"
"2","","1"
"3","x'); drop table pg_check; --",""

"n"
"3"
```

`sql.bend` takes the host, the port, the user, the database and the SQL,
and the password from `PGPASSWORD`. It prints each table as CSV, and the
command tag of a statement with no rows.

## The API

| Def | Result |
| --- | --- |
| `Pg.connect(Config{host, port, user, password, database})` | `IO(Try(Conn))`: a connection that is ready, or the error. |
| `Pg.query(conn, sql)` | `IO(Conn & Rows())`: the simple protocol. The text can hold many statements; each one gives a `Table`. |
| `Pg.exec(conn, sql, params)` | The same for one statement with `$1`, `$2`, ... The values (`Maybe<String>`, `None` is NULL) go apart from the SQL, so a value cannot change the statement. |
| `Pg.close(conn)` | Sends Terminate and closes the socket. |
| `Pg.with(r, c => res => ...)` | Takes apart the connection and the result of a call. |
| `Pg.frame(table)` | The `frame` of a table. NULL becomes empty text. |

A `Table` has its columns (name and type oid), its rows as text values
(`Maybe<String>`, as PostgreSQL writes them) and its command tag. An
error is `NetError`, `ProtocolError`, `AuthError` or `ServerError` with
the fields of the server (`severity`, the SQLSTATE `code`, `message`,
`detail`). After a `ServerError` the connection is ready for the next
call.

A connection is a `Type` (it holds the socket), so each call takes it and
gives it back:

```python
def go(r: P.Try(P.Conn)) -> IO(Unit):
  match r:
    case Fail{e}:
      IO.print(P.Error.show(e))
    case Done{conn}:
      IO.bind(P.Conn & P.Rows(), Unit, P.Pg.exec(conn, "select $1::int + 1", [Some{"41"}]),
        r2 => P.Pg.with(P.Rows(), Unit, r2, c => res => P.Pg.close(c)))
```

## The files

| File | Contents |
| --- | --- |
| `wire.bend` | The messages of both directions (`Front`, `Back`), their bytes, frames, UTF-8. Pure. |
| `scram.bend` | The client steps of SCRAM-SHA-256 (RFC 5802, RFC 7677). Pure. |
| `pg.bend` | Connections, login, queries, results. IO. |
| `sql.bend` | The program above. |

## Laws and checks

```bash
bend pg/PROOF.bend                     # the laws: ALL PROOFS CHECK
bend pg/check.bend                     # the codec and SCRAM
AITHER_PG_PORT=55432 bend pg/check.bend   # and a real PostgreSQL
```

- `cstr_cut`: a C string is cut at its zero byte: the text, then the rest.
- `frame_cut`: a frame that is written and cut from the front of a stream
  gives the same frame and the rest of the stream. The law takes as a
  hypothesis that the four length bytes give the length back (U32
  arithmetic is not computed by the checker on a variable).

`check.bend` writes, cuts and reads each message of both directions, and
checks SCRAM with the example of RFC 7677. With `AITHER_PG_PORT`, it also
logs in three ways, makes a table, inserts with parameters (UTF-8,
quotes, NULL, and a value that looks like SQL), reads the rows, gets an
error with its SQLSTATE and goes on, refuses a wrong password, and makes a
frame. The test server it wants:

```bash
initdb -D /tmp/pgdata -U postgres --auth=trust
cat > /tmp/pgdata/pg_hba.conf <<'EOF'
host all trusty   127.0.0.1/32 trust
host all postgres 127.0.0.1/32 trust
host all clear    127.0.0.1/32 password
host all all      127.0.0.1/32 scram-sha-256
EOF
postgres -D /tmp/pgdata -p 55432 -k /tmp -c listen_addresses=127.0.0.1 &
psql -h /tmp -p 55432 -U postgres -c "create user trusty superuser" \
  -c "create user aither password 'secret' superuser" \
  -c "create user clear password 'plain' superuser" -c "create database aither owner aither"
```

## Limits

- No TLS yet (it needs the crypto project). Use pg on 127.0.0.1 or on the
  tailnet. A server that asks for MD5, Kerberos or a certificate is
  refused with an error that names the code.
- The password goes into SCRAM as UTF-8 with no SASLprep: a password with
  only ASCII characters always works.
- Values are text. No binary formats, no COPY, no LISTEN as an API (a
  notification is read and dropped), no pool, no cancel.
- A result is read whole into memory, as lists (16 bytes or more for each
  byte of a value). Fine for metadata; a large table needs packed bytes
  (AD-3).
