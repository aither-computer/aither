# The socket part of an HTTP server: read one request from a connection,
# answer it, close. Each connection is its own computation, so a slow
# answer does not stop the others.
#
# A server keeps its own loop, because only it knows its settings. It
# makes the handler of each connection there:
#
#   def Server.loop(fuel: Nat, listener: Listener, +cfg: Config) -> IO(Unit):
#     match fuel:
#       case 0n:
#         Listener.close(listener)
#       case 1n+p:
#         IO.bind(Listener & S.Res(Socket), Unit, TCP.accept(listener),
#           r => S.Server.accept(16n, req => Serve.request(cfg, req), r,
#             l => Server.loop(p, l, cfg)))
#
# 16n: the count of reads of 64 KB for one request (1 MB).

import Base
import ./http.bend as H

def Res(-A: Type) -> Type:
  Result<&1, &1, U32 & String, A>

def Got() -> Type:
  Socket & Maybe<&2, H.Request>

def Server.read.step(all: List<&2, U32>, sock: Socket, parse: H.Parse,
  more: Socket -> List<&2, U32> -> IO(Got())) -> IO(Got()):
  match parse:
    case H.More{}:
      more(sock, all)
    case H.Bad{}:
      IO.pure(Got(), (sock, None{}))
    case H.Full{req}:
      IO.pure(Got(), (sock, Some{req}))

def Server.read.res(acc: List<&2, U32>, sock: Socket,
  res: Res(Maybe<&1, List<&2, U32>>),
  more: Socket -> List<&2, U32> -> IO(Got())) -> IO(Got()):
  match res:
    case Fail{e}:
      IO.pure(Got(), (sock, None{}))
    case Done{None{}}:
      IO.pure(Got(), (sock, None{}))
    case Done{Some{chunk}}:
      +all = List.append(&2, U32, acc, chunk)
      Server.read.step(all, sock, H.Http.parse(all), more)

def Server.read.got(acc: List<&2, U32>,
  r: Socket & Res(Maybe<&1, List<&2, U32>>),
  more: Socket -> List<&2, U32> -> IO(Got())) -> IO(Got()):
  (sock, res) = r
  Server.read.res(acc, sock, res, more)

# Reads the socket until a request is complete. fuel: the count of reads
# that are left; it sets the limit of the size of a request.
def Server.read(fuel: Nat, sock: Socket, acc: List<&2, U32>) -> IO(Got()):
  match fuel:
    case 0n:
      IO.pure(Got(), (sock, None{}))
    case 1n+p:
      IO.bind(Socket & Res(Maybe<&1, List<&2, U32>>), Got(),
        TCP.recv_bytes(sock, 65536),
        r => Server.read.got(acc, r, s => all => Server.read(p, s, all)))

def Server.send.done(
  r: Socket & Result<&1, &1, (U32 & String) & String, Unit>) -> IO(Unit):
  (sock, res) = r
  Socket.close(sock)

def Server.send(sock: Socket, text: String) -> IO(Unit):
  IO.bind(Socket & Result<&1, &1, (U32 & String) & String, Unit>, Unit,
    TCP.send(sock, text), Server.send.done)

def Server.reply(handle: H.Request -> IO(String), sock: Socket,
  req: Maybe<&2, H.Request>) -> IO(Unit):
  match req:
    case None{}:
      Socket.close(sock)
    case Some{req}:
      IO.bind(String, Unit, handle(req), Server.send(sock))

def Server.answer(handle: H.Request -> IO(String), got: Got()) -> IO(Unit):
  (sock, req) = got
  Server.reply(handle, sock, req)

# One connection: one request, one response. reads: the count of reads
# of 64 KB that a request can take.
def Server.serve(reads: Nat, handle: H.Request -> IO(String), sock: Socket) -> IO(Unit):
  IO.bind(Got(), Unit, Server.read(reads, sock, Nil{}), got => Server.answer(handle, got))

def Server.accept.res(reads: Nat, handle: H.Request -> IO(String), listener: Listener,
  res: Res(Socket), next: Listener -> IO(Unit)) -> IO(Unit):
  match res:
    case Fail{e}:
      next(listener)
    case Done{sock}:
      IO.bind(Unit, Unit, IO.spawn(Unit, Server.serve(reads, handle, sock)),
        u => next(listener))

# Serves the connection of an accept with handle, then calls next with
# the listener.
def Server.accept(reads: Nat, handle: H.Request -> IO(String), r: Listener & Res(Socket),
  next: Listener -> IO(Unit)) -> IO(Unit):
  (listener, res) = r
  Server.accept.res(reads, handle, listener, res, next)
