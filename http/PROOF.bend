# The proofs of the laws in LAWS.bend. Run: bend http/PROOF.bend

import Base
import ./http.bend as H
import ./LAWS.bend as Laws

def Laws.cut_prefix(p, s, ok):
  match p:
    case SNil{}:
      {==}
    case SCon{+c, +t}:
      (e, more) = ok
      %e : {Some{s} == Bool.pick(Unit -> Maybe<&2, String>, _, u => H.Text.cut(t, String.append(t, s)), u => None{})(Unit{}) : Maybe<&2, String>}
      Laws.cut_prefix(t, s, more)

def Laws.param_first(key, value, rest, ok):
  %Laws.cut_prefix(key, value, ok) : {value == H.Http.param.put(_, H.Http.param.in(rest, key)) : String}
  {==}
