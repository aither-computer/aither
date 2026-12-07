# The laws of the frame package. bend frame/PROOF.bend checks that each
# one holds.

import Base
import ./csv.bend as C
import ./frame.bend as F

# CSV
# ---

# Rows that go to CSV text and back do not change.
law round_trip:
  for rows: C.Rows()
  {C.Csv.decode(C.Csv.encode(rows)) == rows : C.Rows()}

# Frames
# ------

# A column has one value for each field, as numbers or as text.
law column_size:
  for name: String
  for +xs: List<&2, String>
  {F.Column.size(F.Column.of(name, xs)) == List.length(&2, String, xs) : Nat}

# Each column of a frame from rows has one value for each row, also when
# a row has too few or too many fields.
law build_valid:
  for names: List<&2, String>
  for +rows: List<&2, List<&2, String>>
  {F.Frame.valid(F.Frame.build(names, rows)) == True{} : Bool}

# A text column gives one class number for each row.
law codes_count:
  for +xs: List<&2, String>
  {List.length(&2, U32, F.Codes.list(F.Codes.of(xs))) == List.length(&2, String, xs) : Nat}
