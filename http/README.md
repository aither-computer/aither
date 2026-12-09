# http

HTTP/1.1 for the servers of aither: the notebook, the console and
`serve`. It reads a request from the bytes of a socket and writes the text
of a response. The connection closes after each response, so a response
needs no length. The package imports only Base.

| Def | Result |
| --- | --- |
| `Http.parse(bytes)` | `More` while the head or the body (by `Content-Length`) is not complete, `Bad`, or `Full{Request{method, path, query, body}}`. The body is UTF-8. |
| `Http.param(query, key)` | The first value of the key in `a=1&b=2`, or empty. No percent decoding. |
| `Http.response(status, type, body)` | The text of a response. |
| `Http.html(body)`, `Http.text(status, body)` | The same with a content type. |
| `Utf8.decode(bytes)` | The text of UTF-8 bytes. |
| `Server.accept(reads, handler, r, next)` (`server.bend`) | Reads one request from an accepted connection, answers it with the handler, and closes it. |
| `Client.post`, `Client.get` (`client.bend`) | One request on its own connection, and the answer (`Reply{status, body}`). |

Each server keeps its own small loop that makes the handler of each
connection with its settings (`Server.loop` in `notebook/main.bend`), and
calls `Server.accept`.

```bash
bend http/PROOF.bend   # the laws
bend http/check.bend   # requests, params, responses
```

- `cut_prefix`: a text that starts with `p` is cut after `p`.
- `param_first`: the first part `key=value` of a query gives the value.

Both take as a hypothesis that each character of the key is equal to
itself: the checker does not compute `Char.is_eq` on a variable.

## Limits

- No chunked bodies, no keep-alive, no percent decoding of the query.
- Headers other than `Content-Length` are not read.
- The bytes are a list: about 16 bytes of memory for each byte of a
  request.
