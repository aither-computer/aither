# The laws of http. bend http/PROOF.bend checks that each one holds.
#
# The checker does not compute Char.is_eq on a variable, so the laws take
# as a hypothesis that each character of the key is equal to itself
# (Same). check.bend tests the parser on real requests.

import Base
import ./http.bend as H

# Each character of s is equal to itself.
def Same(s: String) -> Type:
  match s:
    case SNil{}:
      Unit
    case SCon{c, t}:
      {True{} == Char.is_eq(c, c) : Bool} & Same(t)

# A text that starts with p is cut after p.
law cut_prefix:
  for +p: String
  for +s: String
  for ok: Same(p)
  {Some{s} == H.Text.cut(p, String.append(p, s)) : Maybe<&2, String>}

# The first part "key=value" of a query gives the value of the key.
law param_first:
  for +key: String
  for +value: String
  for +rest: List<&2, String>
  for ok: Same(key)
  {value == H.Http.param.in(String.append(key, value) <> rest, key) : String}
