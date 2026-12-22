import Aither

/- The record format of cache entries and the cached interpreter. The functions
   named in the statements below are the extracted Rust of `aither-wire`.

   Format: `decode_encode`, `encode_decode`, `encode_injective`, `key_injective`,
   and `encode_total` and `decode_total`, which say that neither can panic,
   overflow or diverge, whatever the input.
   Cache: `equal_keys`, `run_eq`, `run_collision` and `lookup_saved`.

   The cache laws assume `Pure` of the steps and `Honest` of the store. Nothing
   here assumes that a hash has no collisions: no hash occurs in this code, and
   `Honest` lets a store answer one key with the entry of another.

   Not covered: running out of memory or stack, which the model does not have;
   the files, SHA-256 and serde of `aither-cache`; and time. A store is modelled
   as a function of the key, so within one run it does not change. Each lookup
   is proved for *every* honest store, which is why a store that other
   processes fill and empty meanwhile is still safe, but that step from one
   lookup to a changing store is an argument, not a theorem. -/
namespace Wire
open Aeneas Aeneas.Std Result aither aither.aither_pipe aither.aither_wire

/-! ## Byte strings -/

abbrev Bytes := alloc.vec.Vec U8
abbrev Data := Value Bytes

theorem ok_inj {α} {a b : α} (h : (ok a : Result α) = ok b) : a = b := by simpa using h

theorem value_of {α} {m : Result α} {p : α → Prop} (h : WP.spec m p) : ∃ y, m = ok y ∧ p y := by
  cases m <;> simp_all

/-- `l` as a Rust vector, if it is within `MAX_BYTES`. -/
def fit (l : List U8) : Option Bytes :=
  if h : l.length ≤ MAX_BYTES.val then some (.from l (by scalar_tac)) else none

theorem fit_some {l : List U8} {v : Bytes} : fit l = some v ↔ v.val = l ∧ l.length ≤ MAX_BYTES.val := by
  unfold fit
  split
  · simp only [Option.some.injEq, alloc.vec.Vec.eq_iff]; simp_all; exact eq_comm
  · simp_all

theorem fit_none {l : List U8} : fit l = none ↔ MAX_BYTES.val < l.length := by
  unfold fit; split <;> simp_all

theorem max_bytes : MAX_BYTES.val = 1073741824 := by simp [global_simps]

theorem clone_bytes (l : List U8) :
    List.clone (liftFun1 core.clone.impls.CloneU8.clone) l = ok ⟨l, rfl⟩ := by
  obtain ⟨y, h, e, -⟩ := value_of (List.clone_spec (clone := liftFun1 core.clone.impls.CloneU8.clone) (l := l) (by simp))
  rw [h]; congr; exact Subtype.ext e

theorem extend_eq (out : Bytes) (b : Slice U8) (h : out.length + b.length ≤ MAX_BYTES.val) :
    alloc.vec.Vec.extend_from_slice core.clone.CloneU8 out b =
      ok (.from (out.val ++ b.val) (by simp; scalar_tac)) := by
  unfold alloc.vec.Vec.extend_from_slice
  rw [dite_eq_left (by scalar_tac)]
  rw [clone_bytes, bind_tc_eq, bind_ok]

theorem append_eq (out : Bytes) (b : Slice U8) : append out b = ok (fit (out.val ++ b.val)) := by
  have := max_bytes
  unfold append
  simp only
  split
  · rw [fit_none.2]; simp; scalar_tac
  · obtain ⟨n, hn, e⟩ := value_of (Usize.sub_spec (x := MAX_BYTES) (y := alloc.vec.Vec.len out) (by scalar_tac))
    simp only [hn, bind_ok]
    split
    · rw [fit_none.2]; simp; scalar_tac
    · rw [extend_eq _ _ (by scalar_tac), bind_ok]
      exact congrArg ok (fit_some.2 ⟨by simp, by simp; scalar_tac⟩).symm

/-- The length of `b` as a leaf records it. -/
def lenB (b : List U8) : List U8 := (core.num.U32.to_le_bytes ⟨BitVec.ofNat 32 b.length⟩).val

@[simp] theorem lenB_length (b) : (lenB b).length = 4 := by
  simp [lenB]

theorem le_bytes (l : List Byte) : (BitVec.fromLEBytes l).toLEBytes = l := by
  apply List.ext_getElem
  · simp; omega
  · intro i h1 h2
    apply BitVec.eq_of_getElem_eq
    intro j hj
    have a := BitVec.getElem!_toLEBytes (BitVec.fromLEBytes l) i j hj
    rw [BitVec.fromLEBytes_getElem!] at a
    have e1 : (8 * i + j) / 8 = i := by omega
    have e2 : (8 * i + j) % 8 = j := by omega
    rw [e1, e2] at a
    simp only [getElem!_pos, h1, h2, hj] at a
    rw [a, Byte.testBit, ← BitVec.getElem_eq_testBit_toNat]

theorem bytes_bv (l : List Byte) : List.map U8.bv (List.map (@UScalar.mk UScalarTy.U8) l) = l := by
  induction l <;> simp_all

theorem bv_bytes (l : List U8) : List.map (@UScalar.mk UScalarTy.U8) (List.map U8.bv l) = l := by
  induction l <;> simp_all

theorem from_congr {l l' : List Byte} (h : l = l') :
    (BitVec.fromLEBytes l).toNat = (BitVec.fromLEBytes l').toNat := by rw [h]

theorem to_cast {n m} (h : n = m) (b : BitVec n) : (b.cast h).toLEBytes = b.toLEBytes := by
  subst h; rfl

theorem le_round (x : U32) : core.num.U32.from_le_bytes (core.num.U32.to_le_bytes x) = x := by
  apply UScalar.eq_of_val_eq
  change (BitVec.cast (by simp) (BitVec.fromLEBytes (List.map U8.bv (core.num.U32.to_le_bytes x).val))).toNat = x.bv.toNat
  have h : List.map U8.bv (core.num.U32.to_le_bytes x).val = x.bv.toLEBytes := by
    rw [core.num.U32.to_le_bytes, Array.from_val]
    exact bytes_bv _
  rw [BitVec.toNat_cast, from_congr h, BitVec.fromLEBytes_toLEBytes (by decide), BitVec.toNat_cast]

theorem le_round' (x : Array U8 4#usize) :
    core.num.U32.to_le_bytes (core.num.U32.from_le_bytes x) = x := by
  apply Std.Array.ext
  rw [core.num.U32.to_le_bytes, Array.from_val, core.num.U32.from_le_bytes, to_cast, le_bytes]
  exact bv_bytes _

theorem lenB_u32 (b : List U8) (n : U32) (h : n.val = b.length) :
    lenB b = (core.num.U32.to_le_bytes n).val := by
  have : n = ⟨BitVec.ofNat 32 b.length⟩ := by
    apply UScalar.eq_of_val_eq
    change _ = (BitVec.ofNat 32 b.length).toNat
    rw [BitVec.toNat_ofNat, ← h, Nat.mod_eq_of_lt]
    scalar_tac
  rw [lenB, this]

/- Rust's `?` on an `Option`, as Aeneas translates it. -/
@[simp] theorem try_some {T : Type} (v : T) :
    aither.core.option.Option.Insts.CoreOpsTry_traitTry.branch (some v) = ok (.Continue v) := rfl
@[simp] theorem try_none {T : Type} :
    aither.core.option.Option.Insts.CoreOpsTry_traitTry.branch (none : Option T) = ok (.Break none) := rfl
@[simp] theorem try_break {T : Type} :
    aither.core.option.Option.Insts.CoreOpsTry_traitFromResidualOptionNever.from_residual T none = ok none := rfl

theorem put_bytes_eq (out : Bytes) (b : Slice U8) :
    put_bytes out b = ok (fit (out.val ++ lenB b.val ++ b.val)) := by
  have := max_bytes
  unfold put_bytes
  simp only [lift, bind_ok, append_eq]
  split
  · rw [fit_none.2]; simp; scalar_tac
  · have e : lenB b.val = (core.num.U32.to_le_bytes (UScalar.cast .U32 b.len)).val := by
      apply lenB_u32
      rw [UScalar.cast_val_eq]
      simp; scalar_tac
    cases h : fit (out.val ++ (core.num.U32.to_le_bytes (UScalar.cast .U32 b.len)).to_slice.val) with
    | none =>
      simp only [try_none, bind_ok, try_break]
      rw [fit_none.2]
      rw [fit_none] at h; simp at h ⊢; scalar_tac
    | some v =>
      obtain ⟨h, -⟩ := fit_some.1 h
      simp only [try_some, bind_ok, h, e]
      simp

@[simp] theorem deref_val (b : Bytes) : (alloc.vec.Vec.deref b).val = b.val := by simp [alloc.vec.Vec.deref]

theorem split_eq (s : Slice U8) (n : Usize) (h : n.val ≤ s.length) : ∃ a b,
    core.slice.Slice.split_at s n = ok (a, b) ∧ s.val = a.val ++ b.val ∧ a.val.length = n.val := by
  obtain ⟨⟨a, b⟩, e, p⟩ := value_of (core.slice.Slice.split_at.spec s n h)
  simp only [WP.uncurry'_pair] at p
  obtain ⟨la, lb, va, vb⟩ := p
  exact ⟨a, b, e, by rw [va, vb, List.take_append_drop], la⟩

theorem to_vec_eq (s : Slice U8) :
    alloc.slice.Slice.to_vec core.clone.CloneU8 s = ok ⟨s⟩ := by
  obtain ⟨y, h, e⟩ := value_of (alloc.slice.Slice.to_vec_spec core.clone.CloneU8 s (by simp))
  rw [h, e]

theorem take_bytes_split (i : Slice U8) (h : Std.Array U8 4#usize) (t : List U8)
    (e : i.val = h.val ++ t) :
    (t.length < (core.num.U32.from_le_bytes h).val → take_bytes i = ok none) ∧
    ∀ (b : Bytes) (r : Slice U8), t = b.val ++ r.val →
      b.val.length = (core.num.U32.from_le_bytes h).val → take_bytes i = ok (some (b, r)) := by
  have hl : h.val.length = 4 := by simp
  obtain ⟨a, b, s, v, l⟩ := split_eq i 4#usize (by simp [e])
  obtain ⟨ha, rfl⟩ : h.val = a.val ∧ t = b.val :=
    List.append_inj (e.symm.trans v) (by rw [hl, l]; rfl)
  have il : i.val.length = 4 + b.val.length := by rw [v, List.length_append, l]; rfl
  obtain ⟨w, x, y, z, av⟩ : ∃ w x y z, a.val = [w, x, y, z] := by
    match a.val, l with
    | [w, x, y, z], _ => exact ⟨w, x, y, z, rfl⟩
  have four : Array.make 4#usize [w, x, y, z] = h := by
    apply Std.Array.ext
    rw [ha, av]
    simp
  have item {k : Usize} {c : U8} (hk : [w, x, y, z][k.val]? = some c) : Slice.index_usize a k = ok c := by
    have hk' : k.val < a.val.length := by rw [av]; exact (List.getElem?_eq_some_iff.1 hk).1
    obtain ⟨d, hd, e⟩ := value_of (Slice.index_usize_spec a k hk')
    rw [hd, e]
    congr 1
    simp only [← av] at hk
    exact (List.getElem?_eq_some_iff.1 hk).2
  have hc : (UScalar.cast .Usize (core.num.U32.from_le_bytes h)).val = (core.num.U32.from_le_bytes h).val := by
    simp
  unfold take_bytes
  simp only
  rw [ite_eq_right (by scalar_tac), s]
  simp only [bind_ok, lift, uncurry_apply_pair, item (k := 0#usize) (c := w) rfl, item (k := 1#usize) (c := x) rfl,
    item (k := 2#usize) (c := y) rfl, item (k := 3#usize) (c := z) rfl, four]
  constructor
  · intro hn
    rw [ite_eq_left (by scalar_tac)]
  · intro c r hr hl
    have : b.val.length = c.val.length + r.val.length := by rw [hr, List.length_append]
    rw [ite_eq_right (by scalar_tac)]
    obtain ⟨p, q, s, v, l⟩ := split_eq b (UScalar.cast .Usize (core.num.U32.from_le_bytes h)) (by scalar_tac)
    obtain ⟨hp, hq⟩ := List.append_inj (hr.symm.trans v) (by rw [hl, l, hc])
    rw [s]
    simp only [bind_ok, uncurry_apply_pair, to_vec_eq]
    rw [← (Slice.eq_iff _ _).2 hq, ← (alloc.vec.Vec.eq_iff c ⟨p⟩).2 hp]

theorem take_bytes_some {i r : Slice U8} {b : Bytes} (hb : b.val.length < 2 ^ 32)
    (h : i.val = lenB b.val ++ b.val ++ r.val) : take_bytes i = ok (some (b, r)) := by
  let n : U32 := ⟨BitVec.ofNat 32 b.val.length⟩
  have hn : n.val = b.val.length := by
    change (BitVec.ofNat 32 b.val.length).toNat = _
    rw [BitVec.toNat_ofNat, Nat.mod_eq_of_lt hb]
  refine (take_bytes_split i (core.num.U32.to_le_bytes n) (b.val ++ r.val) ?_).2 b r rfl ?_
  · rw [h, List.append_assoc]; rfl
  · rw [le_round, hn]

theorem take_bytes_sound (i : Slice U8) : ∃ o, take_bytes i = ok o ∧
    ∀ b r, o = some (b, r) → i.val = lenB b.val ++ b.val ++ r.val := by
  by_cases hi : i.val.length < 4
  · refine ⟨none, ?_, by simp⟩
    unfold take_bytes
    simp only
    rw [ite_eq_left (by scalar_tac)]
  · let h : Std.Array U8 4#usize := .from (i.val.take 4) (by simp; omega)
    have e : i.val = h.val ++ i.val.drop 4 := by simp [h]
    obtain ⟨no, yes⟩ := take_bytes_split i h _ e
    by_cases hn : (i.val.drop 4).length < (core.num.U32.from_le_bytes h).val
    · exact ⟨none, no hn, by simp⟩
    · let b : Bytes := .from ((i.val.drop 4).take (core.num.U32.from_le_bytes h).val) (by rw [List.length_take, List.length_drop]; have := i.property; omega)
      let r : Slice U8 := .from ((i.val.drop 4).drop (core.num.U32.from_le_bytes h).val)
        (by rw [List.length_drop, List.length_drop]; have := i.property; omega)
      have hb : b.val.length = (core.num.U32.from_le_bytes h).val := by simp [b]; simp at hn; omega
      have hv : i.val.drop 4 = b.val ++ r.val := by simp [b, r]
      refine ⟨_, yes b r hv hb, ?_⟩
      rintro b' r' ⟨⟩
      rw [lenB_u32 _ _ hb.symm, le_round', List.append_assoc, ← hv, ← e]

/-! ## Values -/

/-- The encoding of a value. -/
def dataB : Data → List U8
  | .Unit => [0#u8]
  | .Leaf b => 1#u8 :: (lenB b.val ++ b.val)
  | .Pair (l, r) => 2#u8 :: (dataB l ++ dataB r)

/-- Nesting levels: one for a leaf, one more for each pair around it. -/
def dataD : Data → Nat
  | .Unit | .Leaf _ => 1
  | .Pair (l, r) => max (dataD l) (dataD r) + 1

theorem data_ind {motive : Data → Prop} (unit : motive .Unit) (leaf : ∀ b, motive (.Leaf b))
    (pair : ∀ l r, motive l → motive r → motive (.Pair (l, r))) : ∀ v, motive v
  | .Unit => unit
  | .Leaf b => leaf b
  | .Pair (l, r) => pair l r (data_ind unit leaf pair l) (data_ind unit leaf pair r)

theorem fit_cases (l : List U8) : (fit l = none ∧ ∀ m, fit (l ++ m) = none) ∨
    ∃ v : Bytes, fit l = some v ∧ v.val = l := by
  cases h : fit l with
  | none =>
    refine .inl ⟨rfl, fun m => fit_none.2 ?_⟩
    rw [fit_none] at h
    rw [List.length_append]
    omega
  | some v => exact .inr ⟨v, rfl, (fit_some.1 h).1⟩

theorem pred_eq (d : U32) (h : d ≠ 0#u32) : ∃ e : U32, d - 1#u32 = ok e ∧ d.val = e.val + 1 := by
  have : d.val ≠ 0 := fun e => h (UScalar.eq_of_val_eq e)
  obtain ⟨e, he, v⟩ := value_of (U32.sub_spec (x := d) (y := 1#u32) (by scalar_tac))
  exact ⟨e, he, by scalar_tac⟩

theorem depth_zero {d : U32} (h : d = 0#u32) : d.val = 0 := by rw [h]; rfl

@[simp] theorem tag_val (t : U8) : (Array.to_slice (Array.make 1#usize [t])).val = [t] := by simp

theorem put_value_eq (v : Data) : ∀ (out : Bytes) (d : U32), put_value v out d =
    ok (if dataD v ≤ d.val then fit (out.val ++ dataB v) else none) := by
  induction v using data_ind with
  | unit =>
    intro out d
    unfold put_value
    split
    · rename_i h; simp [dataD, depth_zero h]
    · rename_i h; obtain ⟨e, -, he⟩ := pred_eq d h
      simp [lift, append_eq, dataD, dataB, he]
  | leaf b =>
    intro out d
    unfold put_value
    split
    · rename_i h; simp [dataD, depth_zero h]
    · rename_i h; obtain ⟨e, -, he⟩ := pred_eq d h
      rw [ite_eq_left (by simp [dataD, he])]
      simp only [lift, bind_ok, append_eq, tag_val, dataB]
      rw [List.append_cons _ _ (_ ++ _)]
      obtain ⟨n, m⟩ | ⟨v, n, m⟩ := fit_cases (out.val ++ [1#u8]) <;> rw [n]
      · simp only [try_none, bind_ok, try_break, m]
      · simp only [try_some, bind_ok, put_bytes_eq, m, deref_val, ← List.append_assoc]
  | pair l r hl hr =>
    intro out d
    unfold put_value
    split
    · rename_i h; simp [dataD, depth_zero h]
    · rename_i h; obtain ⟨e, h, he⟩ := pred_eq d h
      simp only [lift, bind_ok, append_eq, tag_val, dataB, uncurry_apply_pair, h, hl, hr]
      rw [List.append_cons _ _ (_ ++ _), ← List.append_assoc]
      obtain ⟨n, m⟩ | ⟨v, n, m⟩ := fit_cases (out.val ++ [2#u8]) <;> rw [n]
      · rw [List.append_assoc, m]; simp
      · simp only [try_some, bind_ok, m, dataD, he]
        by_cases dl : dataD l ≤ e.val
        · obtain ⟨n, m⟩ | ⟨v, n, m⟩ := fit_cases (out.val ++ [2#u8] ++ dataB l) <;> simp only [n, dl, ite_true]
          · simp only [try_none, bind_ok, try_break, m, ite_self]
          · simp only [try_some, bind_ok, m]
            congr 2
            simp; omega
        · simp only [dl, ite_false, try_none, bind_ok, try_break]
          rw [ite_eq_right (by omega)]

theorem tag_eq {i : Slice U8} {t : U8} {l : List U8} (h : i.val = t :: l) : ∃ a r : Slice U8,
    core.slice.Slice.split_at i 1#usize = ok (a, r) ∧ Slice.index_usize a 0#usize = ok t ∧ r.val = l := by
  obtain ⟨a, r, s, v, n⟩ := split_eq i 1#usize (by simp [Slice.length, h])
  have : a.val = [t] ∧ r.val = l := List.append_inj (v.symm.trans h) (by simp [n])
  obtain ⟨d, hd, e⟩ := value_of (Slice.index_usize_spec a 0#usize (by simp [Slice.length, this]))
  exact ⟨a, r, s, by rw [hd, e]; simp [this], this.2⟩

theorem take_value_some (v : Data) : ∀ (i r : Slice U8) (d : U32), i.val = dataB v ++ r.val →
    i.val.length ≤ MAX_BYTES.val → dataD v ≤ d.val → take_value i d = ok (some (v, r)) := by
  have hmax := max_bytes
  induction v using data_ind with
  | unit =>
    intro i r d h hs hd
    obtain ⟨a, r', s, t, e⟩ := tag_eq h
    obtain rfl : r' = r := (Slice.eq_iff _ _).2 (by simpa using e)
    unfold take_value
    rw [ite_eq_right (by rintro rfl; simp [dataD] at hd)]
    change _ = ok (⟨0#8⟩ : U8) at t
    simp [h, s, t, dataB]
  | leaf b =>
    intro i r d h hs hd
    obtain ⟨a, r', s, t, e⟩ := tag_eq h
    unfold take_value
    rw [ite_eq_right (by rintro rfl; simp [dataD] at hd)]
    have : b.val.length < 2 ^ 32 := by rw [h] at hs; simp [dataB] at hs; omega
    change _ = ok (⟨1#8⟩ : U8) at t
    simp [h, s, t, dataB, take_bytes_some this e]
  | pair x y hx hy =>
    intro i r d h hs hd
    have hl := congrArg List.length h
    simp only [dataB, List.cons_append, List.length_cons, List.append_assoc, List.length_append] at hl h
    obtain ⟨a, r', s, t, e⟩ := tag_eq h
    obtain ⟨n, hn, he⟩ := pred_eq d (by rintro rfl; simp [dataD] at hd)
    simp only [dataD] at hd
    let m : Slice U8 := .from (dataB y ++ r.val) (by rw [List.length_append]; have := i.property; omega)
    have hm : m.val = dataB y ++ r.val := by simp [m]
    unfold take_value
    rw [ite_eq_right (by rintro rfl; simp at he)]
    have h1 := hx r' m n (by rw [e, hm]) (by rw [e]; simp; omega) (by omega)
    have h2 := hy m r n hm (by rw [hm]; simp; omega) (by omega)
    change _ = ok (⟨2#8⟩ : U8) at t
    simp [h, s, t, hn, h1, h2, Value.pair]

theorem take_value_sound : ∀ (n : Nat) (i : Slice U8) (d : U32), d.val = n → ∃ o, take_value i d = ok o ∧
    ∀ v r, o = some (v, r) → i.val = dataB v ++ r.val ∧ dataD v ≤ d.val := by
  intro n
  induction n with
  | zero =>
    intro i d hd
    refine ⟨none, ?_, by simp⟩
    unfold take_value
    rw [ite_eq_left (UScalar.eq_of_val_eq hd)]
  | succ n ih =>
    intro i d hd
    have hz : d ≠ 0#u32 := by rintro rfl; simp at hd
    unfold take_value
    rw [ite_eq_right hz]
    cases hi : i.val with
    | nil => exact ⟨none, by simp [hi], by simp⟩
    | cons t l =>
      obtain ⟨a, r', s, ht, e⟩ := tag_eq hi
      obtain ⟨m, hm, he⟩ := pred_eq d hz
      simp only [core.slice.Slice.is_empty, bind_ok, Slice.length, hi, List.length_cons, s, uncurry_apply_pair, ht, hm]
      simp only [Nat.add_eq_zero_iff, one_ne_zero, and_false, decide_false, Bool.false_eq_true, ite_false]
      split
      · exact ⟨_, rfl, by rintro v r ⟨⟩; exact ⟨by simp [dataB, e]; rfl, by simp [dataD, he]⟩⟩
      · obtain ⟨o, h, p⟩ := take_bytes_sound r'
        rcases o with - | ⟨b, r⟩
        · exact ⟨none, by simp [h], by simp⟩
        · refine ⟨some (.Leaf b, r), by simp [h], ?_⟩
          rintro v r ⟨⟩
          exact ⟨by simp [dataB, ← e, p _ _ rfl]; rfl, by simp [dataD, he]⟩
      · obtain ⟨o, h, p⟩ := ih r' m (by omega)
        rcases o with - | ⟨x, r⟩
        · exact ⟨none, by simp [h], by simp⟩
        · obtain ⟨o, h', q⟩ := ih r m (by omega)
          rcases o with - | ⟨y, r₂⟩
          · exact ⟨none, by simp [h, h'], by simp⟩
          · refine ⟨some (.Pair (x, y), r₂), by simp [h, h', Value.pair], ?_⟩
            rintro v r ⟨⟩
            obtain ⟨p, dp⟩ := p _ _ rfl
            obtain ⟨q, dq⟩ := q _ _ rfl
            exact ⟨by simp [dataB, ← e, p, q]; rfl, by simp only [dataD]; omega⟩
      · exact ⟨none, rfl, by simp⟩

/-! ## Pipelines -/

/-- A pipeline of step names, as in Rust. -/
abbrev Named := Pipe (Op Bytes)

/-- The encoding of a pipeline of step names. -/
def codeB : Named → List U8
  | .Id => [0#u8]
  | .Step (.Apply b) => 1#u8 :: (lenB b.val ++ b.val)
  | .Seq (p, q) => 2#u8 :: (codeB p ++ codeB q)
  | .Par (p, q) => 3#u8 :: (codeB p ++ codeB q)
  | .Swap => [4#u8]
  | .Step .Associate => [5#u8]
  | .Step .Unassociate => [6#u8]
  | .Step .AddUnit => [7#u8]
  | .Step .DropUnit => [8#u8]

/-- Nesting levels of a pipeline, counted as for values. -/
def codeD : Named → Nat
  | .Id | .Swap | .Step _ => 1
  | .Seq (p, q) | .Par (p, q) => max (codeD p) (codeD q) + 1

/-- The pipeline with each step replaced by its ID. -/
def names {S : Type} (id : S → Bytes) : Pipe (Op S) → Named
  | .Id => .Id
  | .Swap => .Swap
  | .Step (.Apply s) => .Step (.Apply (id s))
  | .Step .Associate => .Step .Associate
  | .Step .Unassociate => .Step .Unassociate
  | .Step .AddUnit => .Step .AddUnit
  | .Step .DropUnit => .Step .DropUnit
  | .Seq (p, q) => .Seq (names id p, names id q)
  | .Par (p, q) => .Par (names id p, names id q)

theorem pipe_ind {S : Type} {motive : Pipe S → Prop} (id : motive .Id) (swap : motive .Swap)
    (step : ∀ s, motive (.Step s)) (seq : ∀ p q, motive p → motive q → motive (.Seq (p, q)))
    (par : ∀ p q, motive p → motive q → motive (.Par (p, q))) : ∀ p, motive p
  | .Id => id
  | .Swap => swap
  | .Step s => step s
  | .Seq (p, q) => seq p q (pipe_ind id swap step seq par p) (pipe_ind id swap step seq par q)
  | .Par (p, q) => par p q (pipe_ind id swap step seq par p) (pipe_ind id swap step seq par q)

theorem put_pipe_eq {S : Type} (code : aither_wire.Code S) (id : S → Bytes)
    (hid : ∀ s, code.id s = ok (id s).deref) (p : Pipe (Op S)) : ∀ (out : Bytes) (d : U32),
    put_pipe code p out d =
      ok (if codeD (names id p) ≤ d.val then fit (out.val ++ codeB (names id p)) else none) := by
  induction p using pipe_ind with
  | id | swap =>
    intro out d
    unfold put_pipe
    split
    · rename_i h; simp [codeD, names, depth_zero h]
    · rename_i h; obtain ⟨e, -, he⟩ := pred_eq d h
      simp [lift, append_eq, codeD, names, codeB, he]
  | step s =>
    intro out d
    unfold put_pipe
    split
    · rename_i h; cases s <;> simp [codeD, names, depth_zero h]
    · rename_i h; obtain ⟨e, -, he⟩ := pred_eq d h
      cases s with
      | Apply s =>
        rw [ite_eq_left (by simp [names, codeD, he])]
        simp only [lift, bind_ok, append_eq, tag_val, codeB, names, hid]
        rw [List.append_cons _ _ (_ ++ _)]
        obtain ⟨n, m⟩ | ⟨v, n, m⟩ := fit_cases (out.val ++ [1#u8]) <;> rw [n]
        · simp only [try_none, bind_ok, try_break, m]
        · simp only [try_some, bind_ok, put_bytes_eq, m, deref_val, ← List.append_assoc]
      | _ => simp [lift, append_eq, codeD, names, codeB, he]
  | seq l r hl hr | par l r hl hr =>
    intro out d
    unfold put_pipe
    split
    · rename_i h; simp [codeD, names, depth_zero h]
    · rename_i h; obtain ⟨e, h, he⟩ := pred_eq d h
      simp only [lift, bind_ok, append_eq, tag_val, codeB, names, uncurry_apply_pair, h, hl, hr]
      rw [List.append_cons _ _ (_ ++ _), ← List.append_assoc]
      generalize [_] = t
      obtain ⟨n, m⟩ | ⟨v, n, m⟩ := fit_cases (out.val ++ t) <;> rw [n]
      · rw [List.append_assoc, m]; simp
      · simp only [try_some, bind_ok, m, codeD, he]
        by_cases dl : codeD (names id l) ≤ e.val
        · obtain ⟨n, m⟩ | ⟨v, n, m⟩ := fit_cases (out.val ++ t ++ codeB (names id l)) <;>
            simp only [n, dl, ite_true]
          · simp only [try_none, bind_ok, try_break, m, ite_self]
          · simp only [try_some, bind_ok, m]
            congr 2
            simp; omega
        · simp only [dl, ite_false, try_none, bind_ok, try_break]
          rw [ite_eq_right (by omega)]

theorem take_pipe_some (p : Named) : ∀ (i r : Slice U8) (d : U32), i.val = codeB p ++ r.val →
    i.val.length ≤ MAX_BYTES.val → codeD p ≤ d.val → take_pipe i d = ok (some (p, r)) := by
  have hmax := max_bytes
  induction p using pipe_ind with
  | id | swap =>
    intro i r d h hs hd
    obtain ⟨a, r', s, t, e⟩ := tag_eq h
    obtain rfl : r' = r := (Slice.eq_iff _ _).2 (by simpa using e)
    unfold take_pipe
    rw [ite_eq_right (by rintro rfl; simp [codeD] at hd)]
    first | change _ = ok (⟨0#8⟩ : U8) at t | change _ = ok (⟨4#8⟩ : U8) at t
    simp [h, s, t, codeB]
  | step b =>
    intro i r d h hs hd
    cases b with
    | Apply b =>
      obtain ⟨a, r', s, t, e⟩ := tag_eq h
      unfold take_pipe
      rw [ite_eq_right (by rintro rfl; simp [codeD] at hd)]
      have : b.val.length < 2 ^ 32 := by rw [h] at hs; simp [codeB] at hs; omega
      change _ = ok (⟨1#8⟩ : U8) at t
      simp [h, s, t, codeB, take_bytes_some this e]
    | _ =>
      obtain ⟨a, r', s, t, e⟩ := tag_eq h
      obtain rfl : r' = r := (Slice.eq_iff _ _).2 (by simpa using e)
      unfold take_pipe
      rw [ite_eq_right (by rintro rfl; simp [codeD] at hd)]
      first
        | change _ = ok (⟨5#8⟩ : U8) at t
        | change _ = ok (⟨6#8⟩ : U8) at t
        | change _ = ok (⟨7#8⟩ : U8) at t
        | change _ = ok (⟨8#8⟩ : U8) at t
      simp [h, s, t, codeB]
  | seq x y hx hy | par x y hx hy =>
    intro i r d h hs hd
    have hl := congrArg List.length h
    simp only [codeB, List.cons_append, List.length_cons, List.append_assoc, List.length_append] at hl h
    obtain ⟨a, r', s, t, e⟩ := tag_eq h
    obtain ⟨n, hn, he⟩ := pred_eq d (by rintro rfl; simp [codeD] at hd)
    simp only [codeD] at hd
    let m : Slice U8 := .from (codeB y ++ r.val) (by rw [List.length_append]; have := i.property; omega)
    have hm : m.val = codeB y ++ r.val := by simp [m]
    unfold take_pipe
    rw [ite_eq_right (by rintro rfl; simp at he)]
    have h1 := hx r' m n (by rw [e, hm]) (by rw [e]; simp; omega) (by omega)
    have h2 := hy m r n hm (by rw [hm]; simp; omega) (by omega)
    first | change _ = ok (⟨2#8⟩ : U8) at t | change _ = ok (⟨3#8⟩ : U8) at t
    simp [h, s, t, hn, h1, h2, Pipe.then, Pipe.par]

theorem take_pipe_sound : ∀ (n : Nat) (i : Slice U8) (d : U32), d.val = n → ∃ o, take_pipe i d = ok o ∧
    ∀ p r, o = some (p, r) → i.val = codeB p ++ r.val ∧ codeD p ≤ d.val := by
  intro n
  induction n with
  | zero =>
    intro i d hd
    refine ⟨none, ?_, by simp⟩
    unfold take_pipe
    rw [ite_eq_left (UScalar.eq_of_val_eq hd)]
  | succ n ih =>
    intro i d hd
    have hz : d ≠ 0#u32 := by rintro rfl; simp at hd
    unfold take_pipe
    rw [ite_eq_right hz]
    cases hi : i.val with
    | nil => exact ⟨none, by simp [hi], by simp⟩
    | cons t l =>
      obtain ⟨a, r', s, ht, e⟩ := tag_eq hi
      obtain ⟨m, hm, he⟩ := pred_eq d hz
      simp only [core.slice.Slice.is_empty, bind_ok, Slice.length, hi, List.length_cons, s, uncurry_apply_pair, ht, hm]
      simp only [Nat.add_eq_zero_iff, one_ne_zero, and_false, decide_false, Bool.false_eq_true, ite_false]
      split
      case h_2 =>
        obtain ⟨o, h, p⟩ := take_bytes_sound r'
        rcases o with - | ⟨b, r⟩
        · exact ⟨none, by simp [h], by simp⟩
        · refine ⟨some (.Step (.Apply b), r), by simp [h], ?_⟩
          rintro v r ⟨⟩
          exact ⟨by simp [codeB, ← e, p _ _ rfl]; rfl, by simp [codeD, he]⟩
      case h_3 | h_4 =>
        obtain ⟨o, h, p⟩ := ih r' m (by omega)
        rcases o with - | ⟨x, r⟩
        · exact ⟨none, by simp [h], by simp⟩
        · obtain ⟨o, h', q⟩ := ih r m (by omega)
          rcases o with - | ⟨y, r₂⟩
          · exact ⟨none, by simp [h, h'], by simp⟩
          · refine ⟨_, by simp only [h, h', bind_ok, try_some, uncurry_apply_pair, Pipe.then, Pipe.par]; rfl, ?_⟩
            rintro v r ⟨⟩
            obtain ⟨p, dp⟩ := p _ _ rfl
            obtain ⟨q, dq⟩ := q _ _ rfl
            exact ⟨by simp [codeB, ← e, p, q]; rfl, by simp only [codeD]; omega⟩
      case h_10 => exact ⟨none, rfl, by simp⟩
      all_goals exact ⟨_, rfl, by rintro v r ⟨⟩; exact ⟨by simp [codeB, e]; rfl, by simp [codeD, he]⟩⟩

/-! ## Keys and entries -/

theorem max_depth : MAX_DEPTH.val = 128 := by simp [global_simps]

/-- The kind byte and format version. -/
def headB : List U8 := [69#u8, 1#u8]

theorem header : HEADER.val = headB := by simp [global_simps, headB]

/-- The encoding of an entry up to the end of its input. -/
def keyB (c : Named) (x : Data) : List U8 := headB ++ codeB c ++ dataB x

theorem eq_bytes (a b : Slice U8) :
    core.slice.cmp.PartialEqSlice.eq core.cmp.PartialEqU8 a b = ok (decide (a.val = b.val)) := by
  obtain ⟨y, h, e⟩ := value_of (core.slice.cmp.PartialEqSlice.eq_homo_spec core.cmp.PartialEqU8 a b (by simp))
  rw [h]
  rw [Slice.eq_iff] at e
  congr 1
  cases y <;> simp_all

theorem take_header_eq (i h : Slice U8) : ∃ o, take_header i h = ok o ∧
    (∀ r, o = some r → i.val = h.val ++ r.val ∧ i.val.length ≤ MAX_BYTES.val) ∧
    (∀ r : Slice U8, i.val = h.val ++ r.val → i.val.length ≤ MAX_BYTES.val → o = some r) := by
  unfold take_header
  simp only
  split
  · exact ⟨none, rfl, by simp, by intro r _ _; scalar_tac⟩
  · split
    · refine ⟨none, rfl, by simp, ?_⟩
      intro r e _
      have := congrArg List.length e
      rw [List.length_append] at this
      scalar_tac
    · obtain ⟨a, b, s, v, l⟩ := split_eq i h.len (by scalar_tac)
      rw [s]
      simp only [bind_ok, uncurry_apply_pair, eq_bytes]
      by_cases e : a.val = h.val
      · refine ⟨some b, by simp [e], ?_, ?_⟩
        · rintro r ⟨⟩; exact ⟨by rw [v, e], by scalar_tac⟩
        · intro r e' _
          rw [v, e] at e'
          rw [(Slice.eq_iff _ _).2 (List.append_cancel_left e')]
      · refine ⟨none, by simp [e], by simp, ?_⟩
        intro r e' _
        exact absurd (List.append_inj (v.symm.trans e') (by rw [l]; simp)).1 e

section
variable {S : Type} (code : aither_wire.Code S) (id : S → Bytes) (hid : ∀ s, code.id s = ok (id s).deref)
include hid

omit hid in
theorem start_eq : append (alloc.vec.Vec.new U8) HEADER = ok (fit headB) := by
  rw [append_eq, header]; simp

omit hid in
theorem start_some : ∃ v : Bytes, fit headB = some v ∧ v.val = headB := by
  obtain ⟨n, -⟩ | h := fit_cases headB
  · rw [fit_none, max_bytes] at n; simp [headB] at n
  · exact h

theorem key_spec (p : Pipe (Op S)) (x : Data) : ∃ o, key code p x = ok o ∧
    ∀ k, o = some k ↔ k.val = keyB (names id p) x ∧ codeD (names id p) ≤ 128 ∧ dataD x ≤ 128 ∧
      (keyB (names id p) x).length ≤ MAX_BYTES.val := by
  obtain ⟨h, n, hv⟩ := start_some
  unfold key
  rw [start_eq, n]
  simp only [bind_ok, try_some, put_pipe_eq code id hid, hv, put_value_eq, max_depth]
  by_cases hc : codeD (names id p) ≤ 128
  · simp only [hc, ite_true, true_and]
    obtain ⟨n, m⟩ | ⟨v, n, m⟩ := fit_cases (headB ++ codeB (names id p))
    · refine ⟨none, by simp [n], fun k => ⟨by simp, ?_⟩⟩
      rintro ⟨-, -, h⟩
      have := fit_none.1 (m (dataB x))
      rw [keyB] at h
      omega
    · refine ⟨_, by simp only [n, bind_ok, try_some, m]; rfl, fun k => ?_⟩
      by_cases hx : dataD x ≤ 128
      · simp [hx, fit_some, keyB]
      · simp [hx]
  · exact ⟨none, by simp [hc], by simp [hc]⟩

theorem step_key_eq (s : S) (x : Data) : cache.step_key code s x = key code (.Step (.Apply s)) x := by
  obtain ⟨h, n, hv⟩ := start_some
  unfold cache.step_key key
  rw [start_eq, n]
  simp only [bind_ok, try_some, put_pipe_eq code id hid, max_depth, lift, append_eq, tag_val, hid,
    names, codeD, codeB, hv]
  rw [ite_eq_left (by decide), List.append_cons _ _ (_ ++ _)]
  obtain ⟨n, m⟩ | ⟨v, n, m⟩ := fit_cases (headB ++ [1#u8]) <;> rw [n]
  · simp only [try_none, bind_ok, try_break, m]
  · simp only [try_some, bind_ok, put_bytes_eq, m, deref_val, ← List.append_assoc]

theorem encode_spec (p : Pipe (Op S)) (x v : Data) : ∃ o, encode code p x v = ok o ∧
    ∀ e, o = some e ↔ e.val = keyB (names id p) x ++ dataB v ∧ codeD (names id p) ≤ 128 ∧
      dataD x ≤ 128 ∧ dataD v ≤ 128 ∧ (keyB (names id p) x ++ dataB v).length ≤ MAX_BYTES.val := by
  obtain ⟨o, h, hk⟩ := key_spec code id hid p x
  unfold encode
  rw [h]
  cases o with
  | none =>
    refine ⟨none, by simp, fun e => ⟨by simp, ?_⟩⟩
    rintro ⟨-, c, d, -, l⟩
    rw [List.length_append] at l
    have b : (keyB (names id p) x).length ≤ MAX_BYTES.val := by omega
    have := (hk (.from _ (by have := max_bytes; scalar_tac))).2 ⟨alloc.vec.Vec.from_val _ _, c, d, b⟩
    simp at this
  | some k =>
    obtain ⟨kv, c, x, -⟩ := (hk k).1 rfl
    refine ⟨_, by simp only [bind_ok, try_some, put_value_eq, max_depth, kv]; rfl, fun e => ?_⟩
    by_cases hv : dataD v ≤ 128
    · simp only [hv, ite_true, fit_some, c, x, true_and]
    · simp [hv]
end

theorem decode_some {i : Slice U8} {c : Named} {x v : Data} (h : i.val = keyB c x ++ dataB v)
    (hs : i.val.length ≤ MAX_BYTES.val) (hc : codeD c ≤ 128) (hx : dataD x ≤ 128) (hv : dataD v ≤ 128) :
    decode i = ok (some (c, x, v)) := by
  have hl := congrArg List.length h
  simp only [keyB, List.append_assoc, List.length_append] at h hl
  have hi := i.property
  let r₁ : Slice U8 := .from (codeB c ++ (dataB x ++ dataB v)) (by simp only [List.length_append]; omega)
  let r₂ : Slice U8 := .from (dataB x ++ dataB v) (by simp only [List.length_append]; omega)
  let r₃ : Slice U8 := .from (dataB v) (by omega)
  let r₄ : Slice U8 := .from [] (by simp)
  have e₁ : r₁.val = codeB c ++ (dataB x ++ dataB v) := by simp [r₁]
  have e₂ : r₂.val = dataB x ++ dataB v := by simp [r₂]
  have e₃ : r₃.val = dataB v := by simp [r₃]
  have e₄ : r₄.val = [] := by simp [r₄]
  obtain ⟨o, h₀, -, t⟩ := take_header_eq i HEADER
  have h₁ := take_pipe_some c r₁ r₂ MAX_DEPTH (by rw [e₁, e₂]) (by rw [e₁]; simp only [List.length_append]; omega)
    (by rw [max_depth]; exact hc)
  have h₂ := take_value_some x r₂ r₃ MAX_DEPTH (by rw [e₂, e₃]) (by rw [e₂]; simp only [List.length_append]; omega)
    (by rw [max_depth]; exact hx)
  have h₃ := take_value_some v r₃ r₄ MAX_DEPTH (by rw [e₃, e₄, List.append_nil]) (by rw [e₃]; omega)
    (by rw [max_depth]; exact hv)
  rw [t r₁ (by rw [header, e₁, h]) hs] at h₀
  unfold decode
  simp [h₀, h₁, h₂, h₃, core.slice.Slice.is_empty, Slice.length, e₄]

theorem decode_sound (i : Slice U8) : ∃ o, decode i = ok o ∧ ∀ c x v, o = some (c, x, v) →
    i.val = keyB c x ++ dataB v ∧ i.val.length ≤ MAX_BYTES.val ∧ codeD c ≤ 128 ∧ dataD x ≤ 128 ∧ dataD v ≤ 128 := by
  unfold decode
  obtain ⟨o, h, p₀, -⟩ := take_header_eq i HEADER
  rcases o with - | r₁
  · exact ⟨none, by simp [h], by simp⟩
  obtain ⟨o, h₁, p₁⟩ := take_pipe_sound _ r₁ MAX_DEPTH rfl
  rcases o with - | ⟨c, r₂⟩
  · exact ⟨none, by simp [h, h₁], by simp⟩
  obtain ⟨o, h₂, p₂⟩ := take_value_sound _ r₂ MAX_DEPTH rfl
  rcases o with - | ⟨x, r₃⟩
  · exact ⟨none, by simp [h, h₁, h₂], by simp⟩
  obtain ⟨o, h₃, p₃⟩ := take_value_sound _ r₃ MAX_DEPTH rfl
  rcases o with - | ⟨v, r₄⟩
  · exact ⟨none, by simp [h, h₁, h₂, h₃], by simp⟩
  obtain ⟨p₀, l⟩ := p₀ _ rfl
  obtain ⟨p₁, d₁⟩ := p₁ _ _ rfl
  obtain ⟨p₂, d₂⟩ := p₂ _ _ rfl
  obtain ⟨p₃, d₃⟩ := p₃ _ _ rfl
  rw [max_depth] at d₁ d₂ d₃
  cases e : r₄.val with
  | nil =>
    refine ⟨some (c, x, v), by simp [h, h₁, h₂, h₃, core.slice.Slice.is_empty, Slice.length, e], ?_⟩
    rintro c x v ⟨⟩
    refine ⟨?_, l, d₁, d₂, d₃⟩
    rw [p₀, p₁, p₂, p₃, e, header]
    simp [keyB]
  | cons => exact ⟨none, by simp [h, h₁, h₂, h₃, core.slice.Slice.is_empty, Slice.length, e], by simp⟩

theorem key_inj {c c' : Named} {x x' : Data} (h : keyB c x = keyB c' x')
    (l : (keyB c x).length ≤ MAX_BYTES.val) (hc : codeD c ≤ 128) (hc' : codeD c' ≤ 128)
    (hx : dataD x ≤ 128) (hx' : dataD x' ≤ 128) : c = c' ∧ x = x' := by
  have h : codeB c ++ dataB x = codeB c' ++ dataB x' := by
    simpa only [keyB, List.append_assoc, List.append_cancel_left_eq] using h
  have hm := max_bytes
  have hu : 1073741824 ≤ Usize.max := by scalar_tac
  simp only [keyB, List.append_assoc, List.length_append] at l
  let i : Slice U8 := .from (codeB c ++ dataB x) (by simp only [List.length_append]; omega)
  let r : Slice U8 := .from (dataB x) (by omega)
  let r' : Slice U8 := .from (dataB x') (by have := congrArg List.length h; simp only [List.length_append] at this; omega)
  let n : Slice U8 := .from [] (by simp)
  have li : i.val.length ≤ MAX_BYTES.val := by simp only [i, Slice.from_val, List.length_append]; omega
  have lr : r.val.length ≤ MAX_BYTES.val := by simp only [r, Slice.from_val]; omega
  have a := take_pipe_some c i r MAX_DEPTH (by simp [i, r]) li (by rw [max_depth]; exact hc)
  have b := take_pipe_some c' i r' MAX_DEPTH (by simp [i, r', h]) li (by rw [max_depth]; exact hc')
  rw [a] at b
  simp only [ok.injEq, Option.some.injEq, Prod.mk.injEq] at b
  obtain ⟨rfl, b⟩ := b
  have a := take_value_some x r n MAX_DEPTH (by simp [r, n]) lr (by rw [max_depth]; exact hx)
  have b := take_value_some x' r n MAX_DEPTH (by rw [b]; simp [r', n]) lr (by rw [max_depth]; exact hx')
  rw [a] at b
  simp only [ok.injEq, Option.some.injEq, Prod.mk.injEq, and_true] at b
  exact ⟨rfl, b⟩

/-! ## The laws of the format -/

/-- A name stands for itself. -/
theorem name_id (b : Bytes) : alloc.vec.VecU8.Insts.Aither_wireCode.id b = ok b.deref := rfl

theorem names_self (c : Named) : names (fun b => b) c = c := by
  induction c using pipe_ind with
  | id | swap => rfl
  | step s => cases s <;> rfl
  | seq _ _ h h' | par _ _ h h' => simp only [names, h, h']

section
variable {S : Type} (code : aither_wire.Code S) (id : S → Bytes) (hid : ∀ s, code.id s = ok (id s).deref)
include hid

/-- **Decoding inverts encoding.** Whenever `encode` returns an entry, `decode`
    returns the pipeline with its steps named by their IDs, the input and the output. -/
theorem decode_encode {p : Pipe (Op S)} {x v : Data} {e : Bytes} (h : encode code p x v = ok (some e)) :
    decode e.deref = ok (some (names id p, x, v)) := by
  obtain ⟨o, h', s⟩ := encode_spec code id hid p x v
  rw [h] at h'
  obtain ⟨b, hc, hx, hv, l⟩ := (s e).1 (ok_inj h').symm
  exact decode_some (by rw [deref_val, b]) (by rw [deref_val, b]; exact l) hc hx hv

/-- **Encoding never fails** by a panic, an overflow or divergence. It gives
    an entry exactly for parts nested at most 128 levels deep whose encoding
    takes at most 2^30 bytes, and otherwise returns `None`. -/
theorem encode_total (p : Pipe (Op S)) (x v : Data) : ∃ o, encode code p x v = ok o ∧
    (o.isSome ↔ codeD (names id p) ≤ 128 ∧ dataD x ≤ 128 ∧ dataD v ≤ 128 ∧
      (keyB (names id p) x ++ dataB v).length ≤ 2 ^ 30) := by
  obtain ⟨o, h, s⟩ := encode_spec code id hid p x v
  refine ⟨o, h, ?_⟩
  rw [Option.isSome_iff_exists]
  have hm : MAX_BYTES.val = 2 ^ 30 := max_bytes
  rw [← hm]
  constructor
  · rintro ⟨e, he⟩; exact ((s e).1 he).2
  · intro hs
    exact ⟨.from _ (by have := hs.2.2.2; scalar_tac), (s _).2 ⟨alloc.vec.Vec.from_val _ _, hs⟩⟩

/-- **Encoding is injective.** -/
theorem encode_injective {p q : Pipe (Op S)} {x y v w : Data} {e : Bytes}
    (h : encode code p x v = ok (some e)) (h' : encode code q y w = ok (some e)) :
    names id p = names id q ∧ x = y ∧ v = w := by
  have := (decode_encode code id hid h).symm.trans (decode_encode code id hid h')
  simpa using this

/-- **Equal keys mean equal code and equal inputs.** -/
theorem key_injective {p q : Pipe (Op S)} {x y : Data} {k : Bytes}
    (h : key code p x = ok (some k)) (h' : key code q y = ok (some k)) :
    names id p = names id q ∧ x = y := by
  obtain ⟨o, e, s⟩ := key_spec code id hid p x
  obtain ⟨o', e', s'⟩ := key_spec code id hid q y
  rw [h] at e; rw [h'] at e'
  obtain ⟨b, c, d, l⟩ := (s k).1 (ok_inj e).symm
  obtain ⟨b', c', d', -⟩ := (s' k).1 (ok_inj e').symm
  exact key_inj (b.symm.trans b') l c c' d d'
end

/-- **Decoding never fails** by a panic, an overflow or divergence, on any bytes. -/
theorem decode_total (i : Slice U8) : ∃ o, decode i = ok o :=
  let ⟨o, h, _⟩ := decode_sound i
  ⟨o, h⟩

/-- **Only canonical bytes decode**: what `decode` accepts is what `encode` returns. -/
theorem encode_decode {i : Slice U8} {c : Named} {x v : Data} (h : decode i = ok (some (c, x, v))) :
    encode alloc.vec.VecU8.Insts.Aither_wireCode c x v = ok (some ⟨i⟩) := by
  obtain ⟨o, h', s⟩ := decode_sound i
  rw [h] at h'
  obtain ⟨b, l, hc, hx, hv⟩ := s c x v (ok_inj h').symm
  obtain ⟨o, e, t⟩ := encode_spec alloc.vec.VecU8.Insts.Aither_wireCode (fun b => b) name_id c x v
  rw [names_self] at t
  rw [e, (t ⟨i⟩).2 ⟨b, hc, hx, hv, by rw [← b]; exact l⟩]

/-! ## The law of the cache -/

abbrev ops {S : Type} (step : Primitive S Bytes) := Op.Insts.Aither_pipePrimitive step

/-- What the caller promises about steps: each has an ID, and what it does
    depends on that ID and the input alone. `does` may reject, panic or diverge. -/
structure Pure {S : Type} (code : aither_wire.Code S) (step : Primitive S Bytes) (id : S → Bytes)
    (does : Bytes → Data → Result (Option Data)) : Prop where
  named : ∀ s, code.id s = ok (id s).deref
  apply : ∀ s x, step.apply s x = does (id s) x

/-- An entry is true if running the code it names on its input gives its output. -/
def TrueEntry (does : Bytes → Data → Result (Option Data)) (e : Slice U8) : Prop :=
  ∀ c x v, decode e = ok (some (c, x, v)) → Pipe.run (ops ⟨does⟩) c x = ok (some v)

/-- What the store promises: it answers, with any true entry or none, for
    whatever key; and it accepts a true entry that starts with its key. -/
structure Honest {C : Type} (st : cache.Store C) (store : C)
    (does : Bytes → Data → Result (Option Data)) : Prop where
  load : ∀ k, ∃ o, st.load store k = ok o ∧ ∀ e, o = some e → TrueEntry does e.deref
  save : ∀ k e, TrueEntry does e → (∃ l, e.val = k.val ++ l) → st.save store k e = ok ()

theorem run_names {S : Type} {code : aither_wire.Code S} {step : Primitive S Bytes} {id : S → Bytes}
    {does : Bytes → Data → Result (Option Data)} (pure : Pure code step id does) (p : Pipe (Op S)) :
    ∀ x, Pipe.run (ops ⟨does⟩) (names id p) x = Pipe.run (ops step) p x := by
  induction p using pipe_ind with
  | id | swap => intro x; unfold Pipe.run; rfl
  | step s =>
    intro x
    unfold Pipe.run
    cases s with
    | Apply s => exact (pure.apply s x).symm
    | _ => rfl
  | seq p q hp hq =>
    intro x
    unfold Pipe.run
    simp only [names, uncurry_apply_pair, hp, hq]
  | par p q hp hq =>
    intro x
    unfold Pipe.run
    simp only [names, uncurry_apply_pair, hp, hq]

/-- Work after a step that changes nothing on success changes nothing. -/
theorem bind_same {α} {m : Result α} {f : α → Result α} (h : ∀ a, m = ok a → f a = ok a) :
    Aeneas.Std.bind m f = m := by
  cases m with
  | ret a => rw [bind_ok, h a rfl]
  | div => simp
  | vis e k =>
    cases e with
    | fail e => rw [bind_vis]; congr 1; funext x; cases x

section
variable {C : Type} {st : cache.Store C} {store : C} {does : Bytes → Data → Result (Option Data)}
  (honest : Honest st store does) {k : Bytes} {c : Named} {x : Data} (hk : k.val = keyB c x)
  (hc : codeD c ≤ 128) (hx : dataD x ≤ 128)
include honest hk hc hx

theorem lookup_true : ∃ o, cache.lookup st store k.deref = ok o ∧
    ∀ v, o = some v → Pipe.run (ops ⟨does⟩) c x = ok (some v) := by
  unfold cache.lookup
  obtain ⟨o, h, t⟩ := honest.load k.deref
  rcases o with - | e
  · exact ⟨none, by simp [h], by simp⟩
  obtain ⟨o, h₀, p₀, -⟩ := take_header_eq e.deref k.deref
  rcases o with - | r
  · exact ⟨none, by simp [h, h₀], by simp⟩
  obtain ⟨o, h₁, p₁⟩ := take_value_sound _ r MAX_DEPTH rfl
  rcases o with - | ⟨v, n⟩
  · exact ⟨none, by simp [h, h₀, h₁], by simp⟩
  cases hn : n.val with
  | cons => exact ⟨none, by simp [h, h₀, h₁, core.slice.Slice.is_empty, Slice.length, hn], by simp⟩
  | nil =>
    refine ⟨some v, by simp [h, h₀, h₁, core.slice.Slice.is_empty, Slice.length, hn], ?_⟩
    rintro v ⟨⟩
    obtain ⟨p₀, l⟩ := p₀ _ rfl
    obtain ⟨p₁, d⟩ := p₁ _ _ rfl
    rw [max_depth] at d
    exact t e rfl c x v (decode_some (by rw [p₀, p₁, hn, deref_val, hk, List.append_nil]) l hc hx d)

theorem remember_ok {v : Data} (h : Pipe.run (ops ⟨does⟩) c x = ok (some v)) :
    cache.remember st store k v = ok () := by
  unfold cache.remember
  simp only [put_value_eq, bind_ok, max_depth, hk]
  by_cases hv : dataD v ≤ 128
  · rw [ite_eq_left hv]
    cases hf : fit (keyB c x ++ dataB v) with
    | none => rfl
    | some e =>
      obtain ⟨he, l⟩ := fit_some.1 hf
      obtain ⟨a, b, s, w, n⟩ := split_eq e.deref k.len (by simp [Slice.length, he, hk])
      have ha : a.val = k.val := (List.append_inj (w.symm.trans (by rw [deref_val, he, ← hk])) (by simp [n])).1
      simp only [s, bind_ok, uncurry_apply_pair]
      refine honest.save a e.deref ?_ ⟨b.val, w⟩
      intro c' x' v' h'
      rw [decode_some (by rw [deref_val, he]) (by rw [deref_val, he]; exact l) hc hx hv] at h'
      obtain ⟨rfl, rfl, rfl⟩ : c = c' ∧ x = x' ∧ v = v' := by simpa using h'
      exact h
  · rw [ite_eq_right hv]
end

section
variable {S C : Type} {code : aither_wire.Code S} {step : Primitive S Bytes} {id : S → Bytes}
  {does : Bytes → Data → Result (Option Data)} {st : cache.Store C} {store : C}
  (pure : Pure code step id does) (honest : Honest st store does)
include pure honest

theorem apply_eq (s : S) (x : Data) :
    cache.Cached.Insts.Aither_pipePrimitiveVecU8.apply code step st ⟨s, store⟩ x = step.apply s x := by
  unfold cache.Cached.Insts.Aither_pipePrimitiveVecU8.apply
  obtain ⟨o, h, t⟩ := key_spec code id pure.named (.Step (.Apply s)) x
  simp only [step_key_eq code id pure.named, h, bind_ok]
  rcases o with - | k
  · rfl
  obtain ⟨hk, hc, hx, -⟩ := (t k).1 rfl
  have hr : Pipe.run (ops ⟨does⟩) (names id (.Step (.Apply s))) x = step.apply s x :=
    (run_names pure _ x).trans (by unfold Pipe.run; rfl)
  obtain ⟨o, h, t⟩ := lookup_true honest hk hc hx
  simp only [h, bind_ok]
  rcases o with - | v
  · refine bind_same fun o ho => ?_
    rcases o with - | v
    · simp only [try_none, bind_ok, try_break]
    · simp only [try_some, bind_ok, remember_ok honest hk hc hx (hr.trans ho)]
  · exact ((hr.symm.trans (t v rfl))).symm

theorem attach_eq (p : Pipe (Op S)) : ∃ q, cache.attach store p = ok q ∧ ∀ x,
    Pipe.run (ops (cache.Cached.Insts.Aither_pipePrimitiveVecU8 code step st)) q x = Pipe.run (ops step) p x := by
  induction p using pipe_ind with
  | id | swap =>
    unfold cache.attach
    exact ⟨_, rfl, fun x => by unfold Pipe.run; rfl⟩
  | step s =>
    unfold cache.attach
    cases s with
    | Apply s => exact ⟨_, rfl, fun x => by unfold Pipe.run; exact apply_eq pure honest s x⟩
    | _ => exact ⟨_, rfl, fun x => by unfold Pipe.run; rfl⟩
  | seq p q hp hq | par p q hp hq =>
    obtain ⟨p', hp, ep⟩ := hp
    obtain ⟨q', hq, eq⟩ := hq
    unfold cache.attach
    refine ⟨_, by simp only [uncurry_apply_pair, hp, hq, bind_ok]; rfl, fun x => ?_⟩
    unfold Pipe.run
    simp only [uncurry_apply_pair, ep, eq]

/-- **A cached run returns what a plain run returns**, also when that is a
    rejection, a panic or no result at all. -/
theorem run_eq (p : Pipe (Op S)) (x : Data) : cache.run code step st store p x = Pipe.run (ops step) p x := by
  obtain ⟨q, hq, eq⟩ := attach_eq pure honest p
  obtain ⟨o, h, t⟩ := key_spec code id pure.named p x
  have hr := run_names pure p x
  unfold cache.run
  cases p with
  | Id | Swap | Step _ => simp only [bind_ok, Bool.false_eq_true, ite_false, hq, eq]
  | Seq _ | Par _ =>
    simp only [bind_ok, ite_true, h, hq, eq]
    rcases o with - | k
    · rfl
    obtain ⟨hk, hc, hx, -⟩ := (t k).1 rfl
    obtain ⟨o, h, t⟩ := lookup_true honest hk hc hx
    simp only [h, bind_ok]
    rcases o with - | v
    · refine bind_same fun o ho => ?_
      rcases o with - | v
      · simp only [try_none, bind_ok, try_break]
      · simp only [try_some, bind_ok, remember_ok honest hk hc hx (hr.trans ho)]
    · exact (hr.symm.trans (t v rfl)).symm

omit honest in
/-- **Equal keys give equal values.** -/
theorem equal_keys {p q : Pipe (Op S)} {x y : Data} {k : Bytes}
    (h : key code p x = ok (some k)) (h' : key code q y = ok (some k)) :
    Pipe.run (ops step) p x = Pipe.run (ops step) q y := by
  obtain ⟨e, rfl⟩ := key_injective code id pure.named h h'
  rw [← run_names pure, ← run_names pure, e]

omit honest in
/-- **A collision is harmless.** `Honest` allows the worst store there is: one
    that answers every key with the same true entry, whatever was asked. -/
theorem run_collision {e : Bytes} (t : TrueEntry does e.deref) (p : Pipe (Op S)) (x : Data) :
    cache.run code step ⟨fun _ _ => ok (some e), fun _ _ _ => ok ()⟩ () p x = Pipe.run (ops step) p x :=
  run_eq pure (store := ()) ⟨fun _ => ⟨some e, rfl, by rintro _ ⟨⟩; exact t⟩, fun _ _ _ _ => rfl⟩ p x

omit honest in
/-- **A saved entry is found.** So `run_eq` is not true merely because
    every lookup misses: no step runs when the store has the entry. -/
theorem lookup_saved {p : Pipe (Op S)} {x v : Data} {k e : Bytes} (hk : key code p x = ok (some k))
    (he : encode code p x v = ok (some e)) (hl : st.load store k.deref = ok (some e)) :
    cache.lookup st store k.deref = ok (some v) := by
  obtain ⟨o, h, t⟩ := key_spec code id pure.named p x
  rw [hk] at h
  obtain ⟨bk, -⟩ := (t k).1 (ok_inj h).symm
  obtain ⟨o, h, t⟩ := encode_spec code id pure.named p x v
  rw [he] at h
  obtain ⟨be, -, -, hv, l⟩ := (t e).1 (ok_inj h).symm
  have hl' := l
  rw [List.length_append] at hl'
  let r : Slice U8 := .from (dataB v) (by have := max_bytes; scalar_tac)
  let n : Slice U8 := .from [] (by simp)
  obtain ⟨o, h₀, -, t⟩ := take_header_eq e.deref k.deref
  rw [t r (by simp [r, be, bk]) (by rw [deref_val, be]; exact l)] at h₀
  have h₁ := take_value_some v r n MAX_DEPTH (by simp [r, n]) (by simp only [r, Slice.from_val]; omega)
    (by rw [max_depth]; exact hv)
  unfold cache.lookup
  simp [hl, h₀, h₁, core.slice.Slice.is_empty, Slice.length, n]
end
end Wire
