# The proofs of the laws in LAWS.bend. Run: bend pg/PROOF.bend
#
# Each lemma has the simple side first, so that a rewrite with it replaces
# the computed side.

import Base
import ../crypto/crypto.bend as C
import ./wire.bend as W
import ./LAWS.bend as Laws

# C strings
# ---------

def Laws.cstr_cut(bs, rest, ok):
  match bs:
    case Nil{}:
      {==}
    case +h <> +t:
      (e, more) = ok
      %e : {Done{W.Raw{h <> t, rest}} == Bool.pick(Unit -> W.Dec(W.Raw), _, u => Done{W.Raw{Nil{}, List.append(&2, U32, t, 0 <> rest)}}, u => W.Raw.cons(h, W.Rd.zero(List.append(&2, U32, t, 0 <> rest))))(Unit{}) : W.Dec(W.Raw)}
      %Laws.cstr_cut(t, rest, more) : {Done{W.Raw{h <> t, rest}} == W.Raw.cons(h, _) : W.Dec(W.Raw)}
      {==}

# Frames
# ------

law take_len:
  for +body: List<&2, U32>
  for +rest: List<&2, U32>
  {body == List.take(&2, U32, List.append(&2, U32, body, rest), List.length(&2, U32, body)) : List<&2, U32>}

def take_len(body, rest):
  match body:
    case Nil{}:
      match rest:
        case Nil{}:
          {==}
        case h <> t:
          {==}
    case +h <> +t:
      %take_len(t, rest) : {h <> t == h <> _ : List<&2, U32>}
      {==}

law drop_len:
  for +body: List<&2, U32>
  for +rest: List<&2, U32>
  {rest == List.drop(&2, U32, List.append(&2, U32, body, rest), List.length(&2, U32, body)) : List<&2, U32>}

def drop_len(body, rest):
  match body:
    case Nil{}:
      match rest:
        case Nil{}:
          {==}
        case h <> t:
          {==}
    case +h <> +t:
      drop_len(t, rest)

law lt_len:
  for +body: List<&2, U32>
  for +rest: List<&2, U32>
  {False{} == Nat.is_lt(List.length(&2, U32, List.append(&2, U32, body, rest)), List.length(&2, U32, body)) : Bool}

def lt_len(body, rest):
  match body:
    case Nil{}:
      match rest:
        case Nil{}:
          {==}
        case h <> t:
          {==}
    case +h <> +t:
      lt_len(t, rest)

law cut_body:
  for tag: U32
  for +body: List<&2, U32>
  for +rest: List<&2, U32>
  {Some{W.Cut{W.Frame{tag, body}, rest}} == W.Frame.cut.body(tag, List.length(&2, U32, body), List.append(&2, U32, body, rest)) : Maybe<&2, W.Cut>}

def cut_body(tag, body, rest):
  %lt_len(body, rest) : {Some{W.Cut{W.Frame{tag, body}, rest}} == Bool.pick(Maybe<&2, W.Cut>, _, None{}, Some{W.Cut{W.Frame{tag, List.take(&2, U32, List.append(&2, U32, body, rest), List.length(&2, U32, body))}, List.drop(&2, U32, List.append(&2, U32, body, rest), List.length(&2, U32, body))}}) : Maybe<&2, W.Cut>}
  %take_len(body, rest) : {Some{W.Cut{W.Frame{tag, body}, rest}} == Some{W.Cut{W.Frame{tag, _}, List.drop(&2, U32, List.append(&2, U32, body, rest), List.length(&2, U32, body))}} : Maybe<&2, W.Cut>}
  %drop_len(body, rest) : {Some{W.Cut{W.Frame{tag, body}, rest}} == Some{W.Cut{W.Frame{tag, body}, _}} : Maybe<&2, W.Cut>}
  {==}

def Laws.frame_cut(tag, body, rest, ok):
  %ok : {Some{W.Cut{W.Frame{tag, body}, rest}} == W.Frame.cut.body(tag, _, List.append(&2, U32, body, rest)) : Maybe<&2, W.Cut>}
  cut_body(tag, body, rest)
