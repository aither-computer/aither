# A small HTTP/1.1 client: one request on its own connection, and the
# whole answer up to the close of the connection. The servers of http
# close the connection after each answer.
#
#   r : Client.Try(Client.Reply) <- Client.post("127.0.0.1", 8200, "/predict", "5.1,3.5,1.4,0.2\n")

import Base
import ./http.bend as H

def Res(-A: Type) -> Type:
  Result<&1, &1, U32 & String, A>

def Try(-A: Type) -> Type:
  Result<&2, &1, String, A>

# The status line ("200 OK") and the body of an answer.
type Reply is Data:
  Reply{status: String, body: String}

def Reply.status(r: Reply) -> String:
  match r:
    case Reply{status, body}:
      status

def Reply.body(r: Reply) -> String:
  match r:
    case Reply{status, body}:
      body

def Utf8.char(+c: U32) -> List<&2, U32>:
  Bool.pick(List<&2, U32>, U32.is_lt(c, 128), [c],
    Bool.pick(List<&2, U32>, U32.is_lt(c, 2048),
      [(192 .|. (c >> 6n) : U32), (128 .|. (c .&. 63 : U32) : U32)],
      Bool.pick(List<&2, U32>, U32.is_lt(c, 65536),
        [(224 .|. (c >> 12n) : U32), (128 .|. ((c >> 6n) .&. 63 : U32) : U32),
         (128 .|. (c .&. 63 : U32) : U32)],
        [(240 .|. (c >> 18n) : U32), (128 .|. ((c >> 12n) .&. 63 : U32) : U32),
         (128 .|. ((c >> 6n) .&. 63 : U32) : U32), (128 .|. (c .&. 63 : U32) : U32)])))

# The UTF-8 bytes of a text.
def Utf8.encode(s: String) -> List<&2, U32>:
  match s:
    case SNil{}:
      Nil{}
    case SCon{c, t}:
      List.append(&2, U32, Utf8.char(Char.to_u32(c)), Utf8.encode(t))

# The bytes of a request. Content-Length counts the UTF-8 bytes of the
# body.
def Client.request(method: String, host: String, path: String, body: String) ->
  List<&2, U32>:
  +bytes = Utf8.encode(body)
  List.append(&2, U32, Utf8.encode(method ++ " " ++ path ++ " HTTP/1.1\r\nHost: " ++ host ++
    "\r\nContent-Length: " ++ Nat.show(List.length(&2, U32, bytes)) ++
    "\r\nConnection: close\r\n\r\n"), bytes)

# "HTTP/1.1 200 OK\r" gives "200 OK".
def Reply.status.of(line: String) -> String:
  String.join(List.drop(&2, String, String.split(String.trim(line), ' '), 1n), " ")

# The text before the first blank line, and the text after it.
type Halves is Data:
  Halves{head: String, body: String}

def Halves.cons(c: Char, h: Maybe<&2, Halves>) -> Maybe<&2, Halves>:
  match h:
    case None{}:
      None{}
    case Some{Halves{head, body}}:
      Some{Halves{SCon{c, head}, body}}

def Halves.of(s: String) -> Maybe<&2, Halves>:
  match s:
    case SNil{}:
      None{}
    case SCon{+c, +t}:
      Bool.pick(Unit -> Maybe<&2, Halves>, String.starts_with(SCon{c, t}, "\r\n\r\n"),
        u => Some{Halves{"", String.drop(SCon{c, t}, 4n)}},
        u => Halves.cons(c, Halves.of(t)))(Unit{})

def Reply.halves(h: Maybe<&2, Halves>) -> Try(Reply):
  match h:
    case None{}:
      Fail{"the answer has no end of its head"}
    case Some{Halves{head, body}}:
      Done{Reply{Reply.status.of(Maybe.default(&2, String,
        List.get(&2, String, String.lines(head), 0n), "")), body}}

# The status and the body of the text of an answer.
def Reply.of(text: String) -> Try(Reply):
  Reply.halves(Halves.of(text))

def Client.read.res(acc: List<&2, U32>, sock: Socket, res: Res(Maybe<&1, List<&2, U32>>),
  more: Socket -> List<&2, U32> -> IO(Try(Reply))) -> IO(Try(Reply)):
  match res:
    case Fail{(code, why)}:
      IO.bind(Unit, Try(Reply), Socket.close(sock), u => IO.pure(Try(Reply), Fail{why}))
    case Done{None{}}:
      IO.bind(Unit, Try(Reply), Socket.close(sock), u => IO.pure(Try(Reply), Reply.of(H.Utf8.decode(acc))))
    case Done{Some{chunk}}:
      more(sock, List.append(&2, U32, acc, chunk))

def Client.read.got(acc: List<&2, U32>, r: Socket & Res(Maybe<&1, List<&2, U32>>),
  more: Socket -> List<&2, U32> -> IO(Try(Reply))) -> IO(Try(Reply)):
  (sock, res) = r
  Client.read.res(acc, sock, res, more)

# Reads the answer up to the close. fuel: the count of reads of 64 KB.
def Client.read(fuel: Nat, sock: Socket, acc: List<&2, U32>) -> IO(Try(Reply)):
  match fuel:
    case 0n:
      IO.bind(Unit, Try(Reply), Socket.close(sock), u => IO.pure(Try(Reply), Fail{"the answer is too large"}))
    case 1n+p:
      IO.bind(Socket & Res(Maybe<&1, List<&2, U32>>), Try(Reply), TCP.recv_bytes(sock, 65536),
        r => Client.read.got(acc, r, s => all => Client.read(p, s, all)))

def Client.sent.of(sock: Socket, res: Result<&1, &1, (U32 & String) & List<&2, U32>, Unit>) ->
  IO(Try(Reply)):
  match res:
    case Fail{((code, why), unsent)}:
      IO.bind(Unit, Try(Reply), Socket.close(sock), u => IO.pure(Try(Reply), Fail{why}))
    case Done{u}:
      Client.read(512n, sock, Nil{})

def Client.sent(r: Socket & Result<&1, &1, (U32 & String) & List<&2, U32>, Unit>) -> IO(Try(Reply)):
  (sock, res) = r
  Client.sent.of(sock, res)

def Client.connected(+bytes: List<&2, U32>, r: Res(Socket)) -> IO(Try(Reply)):
  match r:
    case Fail{(code, why)}:
      IO.pure(Try(Reply), Fail{"cannot connect: " ++ why})
    case Done{sock}:
      IO.bind(Socket & Result<&1, &1, (U32 & String) & List<&2, U32>, Unit>, Try(Reply),
        TCP.send_bytes(sock, bytes), Client.sent)

# Sends one request and gives the answer.
def Client.send(method: String, +host: String, port: U32, path: String, body: String) ->
  IO(Try(Reply)):
  IO.bind(Res(Socket), Try(Reply), TCP.connect(host, port),
    r => Client.connected(Client.request(method, host, path, body), r))

def Client.get(+host: String, port: U32, path: String) -> IO(Try(Reply)):
  Client.send("GET", host, port, path, "")

def Client.post(+host: String, port: U32, path: String, body: String) -> IO(Try(Reply)):
  Client.send("POST", host, port, path, body)
