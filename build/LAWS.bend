# The report is empty exactly when every edge satisfies the layer rule
# and has no graph error. An empty problem relies on ordered(e).
import Base
import ./edges.bend as E

law clean_iff_valid:
  for +edges: List<&2, E.Edge>
  {List.is_empty(&2, String, E.report(edges)) == E.all_valid(edges) : Bool}

law no_duplicates:
  for edges: List<&2, E.Edge>
  {E.unique(E.report(edges)) == True{} : Bool}

law bad_edge_reported:
  for +before: List<&2, E.Edge>
  for +edge: E.Edge
  for +after: List<&2, E.Edge>
  for bad: {E.valid(edge) == False{} : Bool}
  {E.has(E.report(List.append(&2, E.Edge, before, edge <> after)), E.diagnostic(edge)) == True{} : Bool}
