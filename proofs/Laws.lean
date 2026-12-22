import Aither
import Mathlib.CategoryTheory.Monoidal.Types.Basic

/- The left sides below are the extracted Rust interpreter, not a second evaluator.
   Sequencing preserves even rejection, panic and divergence. Parallel reordering
   is only valid for independent, total steps on the indicated input shapes. -/
namespace Pipeline
open Aeneas Aeneas.Std aither.aither_pipe CategoryTheory MonoidalCategory
open Pipe (run)

local infixr:58 " ;; " => fun p q => Pipe.Seq (p, q)
local infixr:62 " ** " => fun p q => Pipe.Par (p, q)

variable {S T : Type} (s : Primitive S T) (p q r : Pipe S) (x : Value T)

theorem run_seq : run s (p ;; q) x = (run s p x >>= fun
    | none => .ok none
    | some y => run s q y) := by
  rw [Pipe.run.eq_3, bind_tc_eq]
  apply congrArg (Aeneas.Std.bind (run s p x))
  funext o
  cases o <;> exact bind_ok _ _

theorem id_seq : run s (.Id ;; p) x = run s p x := by
  rw [run_seq, Pipe.run.eq_1, bind_tc_eq, bind_ok]

theorem seq_id : run s (p ;; .Id) x = run s p x := by
  rw [run_seq]
  refine Eq.trans ?_ (bind_pure (run s p x))
  congr 1
  funext o
  cases o with
  | none => rfl
  | some y => exact Pipe.run.eq_1 s y

theorem seq_assoc : run s ((p ;; q) ;; r) x = run s (p ;; q ;; r) x := by
  rw [run_seq, run_seq, run_seq, LawfulMonad.bind_assoc]
  congr 1
  funext o
  cases o with
  | none => exact bind_ok _ _
  | some y => exact (run_seq s q r y).symm

/- A wire is a type with an injective encoding as Rust values. A pipeline
   implements a typed arrow if *every* encoded input returns the encoded
   result. This does not assume totality on unrelated or malformed inputs. -/
variable {A B C D E F : Type}

def unitWire : PUnit ↪ Value T := ⟨fun _ => .Unit, fun _ _ _ => Subsingleton.elim _ _⟩

def pair (a : A ↪ Value T) (b : B ↪ Value T) : A ⊗ B ↪ Value T :=
  ⟨fun v => .Pair (a v.1, b v.2), fun _ _ e => (a.prodMap b).injective (Value.Pair.inj e)⟩

def Implements (program : Pipe S) (a : A ↪ Value T) (b : B ↪ Value T) (f : A ⟶ B) : Prop :=
  ∀ v, run s program (a v) = .ok (some (b (f v)))

/-- Observational equality on a wire, not syntax-tree equality. -/
def Agree (a : A ↪ Value T) (p q : Pipe S) : Prop := ∀ v, run s p (a v) = run s q (a v)

namespace Implements
variable {s} {p q r} {a : A ↪ Value T} {b : B ↪ Value T} {c : C ↪ Value T}
  {d : D ↪ Value T} {e : E ↪ Value T} {f : A ⟶ B} {g : C ⟶ D}

theorem id (s : Primitive S T) (a : A ↪ Value T) : Implements s .Id a a (𝟙 A) :=
  fun v => Pipe.run.eq_1 s (a v)

theorem seq {h : B ⟶ C} (hp : Implements s p a b f) (hq : Implements s q b c h) :
    Implements s (p ;; q) a c (f ≫ h) := by
  intro v
  rw [run_seq, hp v, bind_tc_eq, bind_ok]
  exact hq (f v)

private theorem next {X Y : Type} {m : Result X} {v : X} (h : m = .ok v)
    (k : X → Result Y) : Aeneas.Std.bind m k = k v := by rw [h, bind_ok]

theorem par (hp : Implements s p a b f) (hq : Implements s q c d g) :
    Implements s (p ** q) (pair a c) (pair b d) (f ⊗ₘ g) := by
  rintro ⟨v, w⟩
  change run s _ (.Pair (a v, c w)) = .ok (some (.Pair (b (f v), d (g w))))
  rw [Pipe.run.eq_6]
  refine Eq.trans (next (hp v) _) ?_
  refine Eq.trans (bind_ok _ _) ?_
  refine Eq.trans (next (hq w) _) ?_
  exact bind_ok _ _

theorem swap (s : Primitive S T) (a : A ↪ Value T) (b : B ↪ Value T) :
    Implements s .Swap (pair a b) (pair b a) (β_ A B).hom :=
  fun v => Pipe.run.eq_9 s (a v.1, b v.2)

theorem agree {h : A ⟶ B} (hp : Implements s p a b f) (hq : Implements s q a b h)
    (law : f = h) : Agree s a p q := by
  intro v
  rw [hp, hq, law]

end Implements

-- The structural arrows of Mathlib's symmetric monoidal category of types
-- are themselves represented by Rust pipelines, in both directions.
abbrev ops := Op.Insts.Aither_pipePrimitive s

variable (a : A ↪ Value T) (b : B ↪ Value T) (c : C ↪ Value T) (d : D ↪ Value T)

theorem associate : Implements (ops s) (.Step .Associate)
    (pair (pair a b) c) (pair a (pair b c)) (α_ A B C).hom := by
  intro v
  rw [Pipe.run.eq_2]
  rfl

theorem unassociate : Implements (ops s) (.Step .Unassociate)
    (pair a (pair b c)) (pair (pair a b) c) (α_ A B C).inv := by
  intro v
  rw [Pipe.run.eq_2]
  rfl

theorem leftUnit : Implements (ops s) (.Step .DropUnit) (pair unitWire a) a (λ_ A).hom := by
  intro v
  rw [Pipe.run.eq_2]
  exact bind_ok _ _

theorem addUnit : Implements (ops s) (.Step .AddUnit) a (pair unitWire a) (λ_ A).inv := by
  intro v
  rw [Pipe.run.eq_2]
  exact bind_ok _ _

theorem rightUnit : Implements (ops s) (.Swap ;; .Step .DropUnit)
    (pair a unitWire) a (ρ_ A).hom :=
  (Implements.swap (ops s) a unitWire).seq (leftUnit s a)

theorem addRightUnit : Implements (ops s) (.Step .AddUnit ;; .Swap)
    a (pair a unitWire) (ρ_ A).inv :=
  (addUnit s a).seq (Implements.swap (ops s) unitWire a)

-- The category laws above apply to any primitive. These product laws use
-- typed inputs so, for example, swapping twice is not an identity on a leaf.
theorem par_id : Agree s (pair a b) (.Id ** .Id) .Id :=
  ((Implements.id s a).par (Implements.id s b)).agree
    (Implements.id s (pair a b)) (id_tensorHom_id A B)

theorem symmetry : Agree s (pair a b) (.Swap ;; .Swap) .Id :=
  ((Implements.swap s a b).seq (Implements.swap s b a)).agree
    (Implements.id s (pair a b)) (SymmetricCategory.symmetry A B)

section Naturality
variable {s a b c d} {p q r} {t : Pipe S} {e : E ↪ Value T} {k : F ↪ Value T}
  {f : A ⟶ B} {g : C ⟶ D}

theorem interchange {h : B ⟶ E} {i : D ⟶ F}
    (hp : Implements s p a b f) (hq : Implements s q c d g)
    (hr : Implements s r b e h) (ht : Implements s t d k i) :
    Agree s (pair a c) ((p ** q) ;; (r ** t)) ((p ;; r) ** (q ;; t)) :=
  ((hp.par hq).seq (hr.par ht)).agree ((hp.seq hr).par (hq.seq ht))
    (tensorHom_comp_tensorHom f g h i)

theorem swap_natural (hp : Implements s p a b f) (hq : Implements s q c d g) :
    Agree s (pair a c) ((p ** q) ;; .Swap) (.Swap ;; (q ** p)) :=
  ((hp.par hq).seq (Implements.swap s b d)).agree
    ((Implements.swap s a c).seq (hq.par hp)) (BraidedCategory.braiding_naturality f g)

variable {u v w : Pipe (Op S)}

theorem associate_natural {h : E ⟶ F} (hu : Implements (ops s) u a b f)
    (hv : Implements (ops s) v c d g) (hw : Implements (ops s) w e k h) :
    Agree (ops s) (pair (pair a c) e) (((u ** v) ** w) ;; .Step .Associate)
      (.Step .Associate ;; (u ** v ** w)) :=
  (((hu.par hv).par hw).seq (associate s b d k)).agree
    ((associate s a c e).seq (hu.par (hv.par hw))) (associator_naturality f g h)

theorem left_natural (hu : Implements (ops s) u a b f) :
    Agree (ops s) (pair unitWire a) ((.Id ** u) ;; .Step .DropUnit) (.Step .DropUnit ;; u) :=
  (((Implements.id (ops s) unitWire).par hu).seq (leftUnit s b)).agree
    ((leftUnit s a).seq hu) (leftUnitor_naturality f)

theorem right_natural (hu : Implements (ops s) u a b f) :
    Agree (ops s) (pair a unitWire) ((u ** .Id) ;; .Swap ;; .Step .DropUnit)
      ((.Swap ;; .Step .DropUnit) ;; u) :=
  ((hu.par (Implements.id (ops s) unitWire)).seq (rightUnit s b)).agree
    ((rightUnit s a).seq hu) (rightUnitor_naturality f)

end Naturality

local notation "assocP" => Pipe.Step Op.Associate
local notation "unassocP" => Pipe.Step Op.Unassociate

theorem triangle : Agree (ops s) (pair (pair a unitWire) b)
    (assocP ;; (.Id ** .Step .DropUnit)) ((.Swap ;; .Step .DropUnit) ** .Id) :=
  ((associate s a unitWire b).seq ((Implements.id (ops s) a).par (leftUnit s b))).agree
    ((rightUnit s a).par (Implements.id (ops s) b)) (MonoidalCategory.triangle A B)

theorem pentagon : Agree (ops s) (pair (pair (pair a b) c) d)
    ((assocP ** .Id) ;; assocP ;; (.Id ** assocP)) (assocP ;; assocP) :=
  (((associate s a b c).par (Implements.id (ops s) d)).seq
    ((associate s a (pair b c) d).seq ((Implements.id (ops s) a).par (associate s b c d)))).agree
    ((associate s (pair a b) c d).seq (associate s a b (pair c d)))
    (MonoidalCategory.pentagon A B C D)

theorem hexagon : Agree (ops s) (pair (pair a b) c)
    (assocP ;; .Swap ;; assocP) ((.Swap ** .Id) ;; assocP ;; (.Id ** .Swap)) :=
  ((associate s a b c).seq ((Implements.swap (ops s) a (pair b c)).seq (associate s b c a))).agree
    (((Implements.swap (ops s) a b).par (Implements.id (ops s) c)).seq
      ((associate s b a c).seq ((Implements.id (ops s) b).par (Implements.swap (ops s) a c))))
    (BraidedCategory.hexagon_forward A B C)

theorem hexagon_reverse : Agree (ops s) (pair a (pair b c))
    (unassocP ;; .Swap ;; unassocP) ((.Id ** .Swap) ;; unassocP ;; (.Swap ** .Id)) :=
  ((unassociate s a b c).seq
    ((Implements.swap (ops s) (pair a b) c).seq (unassociate s c a b))).agree
    (((Implements.id (ops s) a).par (Implements.swap (ops s) b c)).seq
      ((unassociate s a c b).seq ((Implements.swap (ops s) a c).par (Implements.id (ops s) b))))
    (BraidedCategory.hexagon_reverse A B C)

end Pipeline
