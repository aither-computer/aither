# The laws of serve. bend serve/PROOF.bend checks that each one holds.
#
# A body is CSV text with one row of numbers on each line. The checker
# does not compute F32.show and F32.read, so the round trip takes as a
# hypothesis that each number comes back from its text (Fits.rows, from
# the laws of track). check.bend tests the parser and the answers.

import Base
import ../learn/learn.bend as L
import ../track/LAWS.bend as TrackLaws
import ./serve.bend as S

# Each number of each row comes back from its text.
def Fits.rows(rows: S.Mat()) -> Type:
  match rows:
    case Nil{}:
      Unit
    case r <> t:
      TrackLaws.Fits.nums(r) & Fits.rows(t)

# The rows that a client writes are the rows that the server reads.
law body_round_trip:
  for +rows: S.Mat()
  for ok: Fits.rows(rows)
  {Done{rows} == S.Body.read(S.Body.text(rows)) : S.Try(S.Mat())}

# A row with the wrong count of features gives an error with its number,
# the count that the model takes, and the count that it has.
law width_error:
  for +r: List<&2, F32>
  for +rest: S.Mat()
  for +want: Nat
  for +row: Nat
  for e: {False{} == Nat.is_eq(List.length(&2, F32, r), want) : Bool}
  {Fail{S.Width{row, want, List.length(&2, F32, r)}} == S.Width.check(r <> rest, want, row) : S.Try(S.Mat())}

# The answer has one prediction for each row.
law answers_count:
  for +probs: S.Mat()
  for +names: List<&2, String>
  {List.length(&2, List<&2, F32>, probs) == List.length(&2, S.Answer, S.Answers.of(probs, names)) : Nat}
