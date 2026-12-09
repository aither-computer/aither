# The proofs of the laws in LAWS.bend. Run: bend serve/PROOF.bend

import Base
import ../frame/csv.bend as C
import ../frame/LAWS.bend as FrameLaws
import ../frame/PROOF.bend as FrameProof
import ../learn/learn.bend as L
import ../track/run.bend as R
import ../track/LAWS.bend as TrackLaws
import ../track/PROOF.bend as TrackProof
import ./serve.bend as S
import ./LAWS.bend as Laws

law read_show:
  for +rows: S.Mat()
  for +row: Nat
  for ok: Laws.Fits.rows(rows)
  {Done{rows} == S.Rows.read(S.Rows.show(rows), row) : S.Try(S.Mat())}

def read_show(rows, row, ok):
  match rows:
    case Nil{}:
      {==}
    case +r <> +t:
      (e, more) = ok
      %TrackProof.nums_read(r, e) : {Done{r <> t} == S.Rows.put(_, row, S.Rows.read(S.Rows.show(t), 1n+row)) : S.Try(S.Mat())}
      %read_show(t, 1n+row, more) : {Done{r <> t} == S.Rows.cons(r, _) : S.Try(S.Mat())}
      {==}

def Laws.body_round_trip(rows, ok):
  %Equal.sym(C.Rows(), C.Csv.decode(C.Csv.encode(S.Rows.show(rows))), S.Rows.show(rows), FrameLaws.round_trip(S.Rows.show(rows))) : {Done{rows} == S.Rows.read(_, 1n) : S.Try(S.Mat())}
  read_show(rows, 1n, ok)

def Laws.width_error(r, rest, want, row, e):
  %e : {Fail{S.Width{row, want, List.length(&2, F32, r)}} == S.Width.put(_, r, row, want, List.length(&2, F32, r), S.Width.check(rest, want, 1n+row)) : S.Try(S.Mat())}
  {==}

law go_count:
  for +probs: S.Mat()
  for +names: List<&2, String>
  {List.length(&2, List<&2, F32>, probs) == List.length(&2, S.Answer, S.Answers.go(probs, L.Rows.argmax(probs), names)) : Nat}

def go_count(probs, names):
  match probs:
    case Nil{}:
      {==}
    case +h <> +t:
      %go_count(t, names) : {1n+List.length(&2, List<&2, F32>, t) == 1n+_ : Nat}
      {==}

def Laws.answers_count(probs, names):
  go_count(probs, names)
