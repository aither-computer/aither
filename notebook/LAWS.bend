# The laws of the notebook. bend PROOF.bend checks that each one holds.

import Base
import ./notebook.bend as N
import ./program.bend as P

# The file format
# ---------------

# A notebook that goes to the lines of a file and back does not change.
law round_trip:
  for cells: List<&2, N.Cell>
  {N.Notebook.decode(N.Notebook.encode(cells)) == cells : List<&2, N.Cell>}

# The line map
# ------------
#
# bend reports an error with a line of the program. These laws make sure
# that the notebook shows the same line in the cell.

# A cell has as many lines in the program as in the notebook.
law same_lines:
  for tag: String
  for last: Bool
  for src: List<&2, String>
  {List.length(&2, String, P.Prog.lines(tag, last, src)) == List.length(&2, String, src) : Nat}

# A line in the first cell of the program is line 1 + n of that cell.
law find_here:
  for cell: Nat
  for size: Nat
  for rest: List<&2, P.Part>
  for n: Nat
  for e: {Nat.is_lt(n, size) == True{} : Bool}
  {P.Prog.find(P.Part{cell, size} <> rest, n) == Some{P.Spot{cell, 1n+n}} : Maybe<&2, P.Spot>}

# A line after the first cell is found in the cells that follow.
law find_skip:
  for cell: Nat
  for +size: Nat
  for rest: List<&2, P.Part>
  for +n: Nat
  {P.Prog.find(P.Part{cell, size} <> rest, Nat.add(size, n)) == P.Prog.find(rest, n) : Maybe<&2, P.Spot>}
