import Laws
import Mathlib.Logic.Relation
import Mathlib.Algebra.BigOperators.Group.Finset.Basic

/- The laptop law: a pipeline split over the workers of one machine gives the
   answer of `Pipe::run`.

   `Run.new`, `Run.take`, `Run.complete`, `Run.finish` and `Pipe.run` below are
   the extracted Rust functions. The only thing modelled by hand is what the
   workers do between those calls: `Event` says that an idle worker takes a job,
   or that a working one delivers the outcome of the job it holds. Any worker
   can be the next to act, so a sequence of events is a schedule, and tasks that
   do not depend on each other finish in every possible order.

   The definitions to read are `Reports`, `Machine`, `Event` and `Reachable`.
   The theorems are the ones under "The laptop law"; the rest is their proof.

   How this relates to the threads of `aither-exec`: each `take` and `complete`
   there happens under one mutex, so the calls of the threads come one after
   another, in some order. That order is a sequence of events here. The laws
   cover all of them. They do not cover the threads themselves. We trust, and
   test, that the executor follows the protocol of `Event`, that `std`'s mutex,
   condition variable and scoped threads work, and that a sleeping worker is
   woken when a task is ready. The laws also say nothing about speed, memory,
   stack depth or a panic in a destructor.

   A step is a function here: its result depends on the step and its input only.
   Rust cannot check that, so a step that reads a clock or shared state is
   outside the law. Floating point is inside it, because the scheduler never
   regroups what a step computes. -/
namespace Laptop
open Aeneas Aeneas.Std aither.aither_pipe aither.aither_plan
open aither.core.option.Option.Insts

variable {S T E W : Type}

/-- The outcome `o` that an executor reports is what the call `m` did. An output
    or rejection is passed on as it is. A panic comes with a payload, and
    `blames` is any relation between payloads and panics that the executor
    keeps for single tasks. A call that never ends has no outcome. -/
def Reports (blames : E → Error → Prop) (m : Result (Option (Value T))) :
    core.result.Result (Option (Value T)) E → Prop
  | .Ok v => m = .ok v
  | .Err p => ∃ e, m = .fail e ∧ blames p e

/-- The scheduler and the job in the hands of each worker. `W` is any type of
    workers; `number` gives each its own number. -/
structure Machine (W S T E : Type) where
  run : Run S T E
  held : W → Option (Job S T)

/-- One step of a schedule. -/
inductive Event [DecidableEq W] (number : W ↪ Usize) (s : Primitive S T)
    (blames : E → Error → Prop) : Machine W S T E → Machine W S T E → Prop
  | take {m : Machine W S T E} {w job run} (idle : m.held w = none)
      (taken : Run.take m.run (number w) = .ok (run, some job)) :
      Event number s blames m ⟨run, Function.update m.held w (some job)⟩
  | finish {m : Machine W S T E} {w job outcome run} (busy : m.held w = some job)
      (reported : Reports blames (Job.run s job) outcome)
      (completed : Run.complete m.run (number w) outcome = .ok run) :
      Event number s blames m ⟨run, Function.update m.held w none⟩

/-! ## What a plan means -/

/-- What Rust's `?` does between two calls. -/
def andThen {A B : Type} (m : Result (Option A)) (k : A → Result (Option B)) : Result (Option B) :=
  m >>= fun
    | none => .ok none
    | some a => k a

@[simp] theorem andThen_none {A B : Type} (k : A → Result (Option B)) :
    andThen (.ok none) k = .ok none := bind_tc_ok _ _
@[simp] theorem andThen_some {A B : Type} (a : A) (k : A → Result (Option B)) :
    andThen (.ok (some a)) k = k a := bind_tc_ok _ _
@[simp] theorem andThen_fail {A B : Type} (e : Error) (k : A → Result (Option B)) :
    andThen (.fail e) k = .fail e := bind_tc_fail _ _

def both (m n : Result (Option (Value T))) : Result (Option (Value T)) :=
  andThen m fun a => andThen n fun b => .ok (some (.Pair (a, b)))

variable (s : Primitive S T)

theorem run_seq (p q : Pipe S) (x : Value T) :
    Pipe.run s (.Seq (p, q)) x = andThen (Pipe.run s p x) (Pipe.run s q) := by
  refine (Pipeline.run_seq s p q x).trans ?_
  unfold andThen
  congr 1
  funext o
  cases o <;> rfl

theorem run_par (p q : Pipe S) (x y : Value T) :
    Pipe.run s (.Par (p, q)) (.Pair (x, y)) = both (Pipe.run s p x) (Pipe.run s q y) := by
  rw [Pipe.run.eq_6]
  change bind _ _ = bind _ _
  congr 1
  funext o
  cases o with
  | none => exact bind_ok _ _
  | some a =>
    refine (bind_ok _ _).trans ?_
    change bind _ _ = bind _ _
    congr 1
    funext o
    cases o <;> exact bind_ok _ _

theorem run_par_shape (p q : Pipe S) (x : Value T) (h : ∀ v, x ≠ .Pair v) :
    Pipe.run s (.Par (p, q)) x = .ok none := by
  rw [Pipe.run.eq_def]
  rcases x with _ | _ | v
  · rfl
  · rfl
  · exact absurd rfl (h v)

/-- `Pipe::run`, but on a plan. It only serves the proof. -/
def exec : Plan S → Value T → Result (Option (Value T))
  | .Task p, x => Pipe.run s p x
  | .Seq (a, b), x => andThen (exec a x) (exec b)
  | .Par (a, b), .Pair (x, y) => both (exec a x) (exec b y)
  | .Par _, _ => .ok none

/-- Splitting succeeds and keeps the meaning. -/
theorem split_exec : ∀ p : Pipe S, ∃ plan width, split p = .ok (plan, width) ∧
    ∀ x : Value T, exec s plan x = Pipe.run s p x
  | .Id => ⟨_, _, by rw [split.eq_def], fun _ => by rw [exec]⟩
  | .Step _ => ⟨_, _, by rw [split.eq_def], fun _ => by rw [exec]⟩
  | .Swap => ⟨_, _, by rw [split.eq_def], fun _ => by rw [exec]⟩
  | .Seq (p, q) => by
    obtain ⟨a, m, ha, ea⟩ := split_exec p
    obtain ⟨b, n, hb, eb⟩ := split_exec q
    rw [split.eq_3]
    change ∃ _ _, Std.bind (split p) _ = _ ∧ _
    simp only [ha, hb, bind_ok, uncurry_apply_pair]
    split <;> rw [bind_ok] <;> split <;> refine ⟨_, _, rfl, fun x => ?_⟩ <;>
      simp only [exec, run_seq, ea, funext eb]
  | .Par (p, q) => by
    obtain ⟨a, m, ha, ea⟩ := split_exec p
    obtain ⟨b, n, hb, eb⟩ := split_exec q
    rw [split.eq_4]
    change ∃ _ _, Std.bind (split p) _ = _ ∧ _
    simp only [ha, hb, bind_ok, uncurry_apply_pair, lift]
    split <;> refine ⟨_, _, rfl, fun x => ?_⟩
    · simp only [exec]
    · rcases x with _ | _ | ⟨x, y⟩
      · rw [exec, run_par_shape] <;> simp
      · rw [exec, run_par_shape] <;> simp
      · rw [exec, run_par, ea, eb]

/-! ## The invariant -/

/-- The numbers of the workers that a state waits for. -/
def running : State S T E → List Usize
  | .Running w => [w]
  | .Seq (a, _) => running a
  | .Par (a, b) => running a ++ running b
  | _ => []

/-- No node waits for something that is already decided. -/
def Settled : State S T E → Prop
  | .Seq (a, _) => Settled a ∧ ∀ o, a ≠ .Done o
  | .Par (a, b) => Settled a ∧ Settled b ∧
    ((∀ o, a ≠ .Done o) ∨ ((∃ v, a = .Done (.Ok (some v))) ∧ ∀ o, b ≠ .Done o))
  | _ => True

/-- What a state will answer: each running task counts for the job its worker
    holds, so `m` is the plain interpreter's answer to what is left. -/
def Means (blames : E → Error → Prop) (number : W ↪ Usize) (held : W → Option (Job S T)) :
    State S T E → Result (Option (Value T)) → Prop
  | .Ready p x, m => m = Pipe.run s p x
  | .Running u, m => ∃ w job, number w = u ∧ held w = some job ∧ m = Job.run s job
  | .Done o, m => Reports blames m o
  | .Seq (a, plan), m => ∃ n, Means blames number held a n ∧ m = andThen n (exec s plan)
  | .Par (a, b), m => ∃ n k, Means blames number held a n ∧ Means blames number held b k ∧
      m = both n k

/-- The number of tasks in a plan. -/
def tasks : Plan S → ℕ
  | .Task _ => 1
  | .Seq (a, b) => tasks a + tasks b
  | .Par (a, b) => tasks a + tasks b

/-- The tasks that no worker has taken yet. -/
def waiting : State S T E → ℕ
  | .Ready _ _ => 1
  | .Seq (a, plan) => waiting a + tasks plan
  | .Par (a, b) => waiting a + waiting b
  | _ => 0

variable {s} {blames : E → Error → Prop} {number : W ↪ Usize} {held : W → Option (Job S T)}

/-- `r` succeeds with a settled state that means `m`, waits only for workers
    in `us` and has at most `n` waiting tasks. -/
def Good (s : Primitive S T) (blames : E → Error → Prop) (number : W ↪ Usize)
    (held : W → Option (Job S T)) (us : List Usize) (n : ℕ) (m : Result (Option (Value T)))
    (r : Result (State S T E)) : Prop :=
  ∃ st, r = .ok st ∧ Means s blames number held st m ∧ (running st).Sublist us ∧
    waiting st ≤ n ∧ Settled st

theorem Good.mono {us vs : List Usize} {n k : ℕ} {m} {r : Result (State S T E)}
    (h : Good s blames number held us n m r) (hu : us.Sublist vs) (hn : n ≤ k) :
    Good s blames number held vs k m r := by
  obtain ⟨st, h, hm, hw, ht, hs⟩ := h
  exact ⟨st, h, hm, hw.trans hu, ht.trans hn, hs⟩

/-- A settled node stays as it is. -/
theorem settle_id (st : State S T E) (h : Settled st) : State.settle st = .ok st := by
  rw [State.settle.eq_def]
  rcases st with _ | _ | _ | ⟨a, plan⟩ | ⟨a, b⟩
  · rfl
  · rfl
  · rfl
  · rcases a with _ | _ | o | _ | _ <;> first | rfl | exact absurd rfl (h.2 o)
  · obtain ⟨-, -, h | ⟨⟨v, rfl⟩, h⟩⟩ := h
    · rcases a with _ | _ | o | _ | _ <;> first | rfl | exact absurd rfl (h o)
    · rcases b with _ | _ | o | _ | _ <;> first | rfl | exact absurd rfl (h o)

theorem settle_seq {a : State S T E} {plan : Plan S} {n}
    (start : ∀ x, Good s blames number held [] (tasks plan) (exec s plan x) (State.start E plan x))
    (ha : Settled a) (hm : Means s blames number held a n) :
    Good s blames number held (running a) (waiting a + tasks plan) (andThen n (exec s plan))
      (State.settle (.Seq (a, plan))) := by
  by_cases h : ∃ o, a = .Done o
  · obtain ⟨o, rfl⟩ := h
    rw [State.settle.eq_def]
    rcases o with (_ | v) | p
    · obtain rfl : n = _ := hm
      exact ⟨_, rfl, by simp [Means, Reports], by simp [running], by simp [waiting], trivial⟩
    · obtain rfl : n = _ := hm
      rw [andThen_some]
      exact (start v).mono (by simp) (by simp)
    · obtain ⟨e, rfl, hb⟩ := hm
      exact ⟨_, rfl, by simpa [Means, Reports] using hb, by simp [running], by simp [waiting],
        trivial⟩
  · have hs : Settled (.Seq (a, plan)) := by
      simp only [Settled]; exact ⟨ha, fun o e => h ⟨o, e⟩⟩
    exact ⟨_, settle_id _ hs, by simp only [Means]; exact ⟨n, hm, rfl⟩, by simp [running],
      by simp [waiting], hs⟩

theorem settle_par {a b : State S T E} {n k} (ha : Settled a) (hb : Settled b)
    (hn : Means s blames number held a n) (hk : Means s blames number held b k) :
    Good s blames number held (running a ++ running b) (waiting a + waiting b) (both n k)
      (State.settle (.Par (a, b))) := by
  by_cases h : ∃ o, a = .Done o
  · obtain ⟨o, rfl⟩ := h
    rcases o with (_ | v) | p
    · obtain rfl : n = _ := hn
      rw [State.settle.eq_def]
      exact ⟨_, rfl, by simp [Means, Reports, both], by simp [running], by simp [waiting], trivial⟩
    · obtain rfl : n = _ := hn
      by_cases h : ∃ o, b = .Done o
      · obtain ⟨o, rfl⟩ := h
        rw [State.settle.eq_def]
        rcases o with (_ | u) | p
        · obtain rfl : k = _ := hk
          exact ⟨_, rfl, by simp [Means, Reports, both], by simp [running], by simp [waiting],
            trivial⟩
        · obtain rfl : k = _ := hk
          exact ⟨.Done (.Ok (some (.Pair (v, u)))), by simp [Value.pair],
            by simp [Means, Reports, both], by simp [running], by simp [waiting], trivial⟩
        · obtain ⟨e, rfl, hp⟩ := hk
          exact ⟨_, rfl, by simpa [Means, Reports, both] using hp, by simp [running],
            by simp [waiting], trivial⟩
      · have hs : Settled (.Par (.Done (.Ok (some v)), b) : State S T E) := by
          simp only [Settled]; exact ⟨trivial, hb, .inr ⟨⟨v, rfl⟩, fun o e => h ⟨o, e⟩⟩⟩
        exact ⟨_, settle_id _ hs, by simp only [Means]; exact ⟨_, k, rfl, hk, rfl⟩,
          by simp [running], by simp [waiting], hs⟩
    · obtain ⟨e, rfl, hp⟩ := hn
      rw [State.settle.eq_def]
      exact ⟨_, rfl, by simpa [Means, Reports, both] using hp, by simp [running],
        by simp [waiting], trivial⟩
  · have hs : Settled (.Par (a, b)) := by
      simp only [Settled]; exact ⟨ha, hb, .inl fun o e => h ⟨o, e⟩⟩
    exact ⟨_, settle_id _ hs, by simp only [Means]; exact ⟨n, k, hn, hk, rfl⟩, by simp [running],
      by simp [waiting], hs⟩

theorem start_good : ∀ (plan : Plan S) (x : Value T),
    Good s blames number held [] (tasks plan) (exec s plan x) (State.start E plan x)
  | .Task p, x => by
    rw [State.start.eq_def]
    exact ⟨_, rfl, by simp [Means, exec], by simp [running], by simp [waiting, tasks], trivial⟩
  | .Seq (a, b), x => by
    obtain ⟨st, h, hm, hr, hw, hs⟩ := start_good a x
    rw [State.start.eq_2]
    change Good _ _ _ _ _ _ _ (Std.bind (State.start E a x) _)
    rw [h, bind_ok, exec]
    exact (settle_seq (start_good b) hs hm).mono hr (by simp only [tasks]; omega)
  | .Par (a, b), x => by
    rcases x with _ | _ | ⟨x, y⟩
    · rw [State.start.eq_def]
      exact ⟨_, rfl, by simp [Means, Reports, exec], by simp [running], by simp [waiting], trivial⟩
    · rw [State.start.eq_def]
      exact ⟨_, rfl, by simp [Means, Reports, exec], by simp [running], by simp [waiting], trivial⟩
    · obtain ⟨st, h, hm, hr, hw, hs⟩ := start_good a x
      obtain ⟨st', h', hm', hr', hw', hs'⟩ := start_good b y
      rw [State.start.eq_def]
      change Good _ _ _ _ _ _ _ (Std.bind (State.start E a x) _)
      rw [h, bind_ok, h', bind_ok, exec]
      exact (settle_par hs hs' hm hm').mono (hr.append hr') (by simp only [tasks]; omega)

/-- Every worker a state waits for holds a job. -/
theorem Means.holds : ∀ {st : State S T E} {m}, Means s blames number held st m →
    ∀ u ∈ running st, ∃ w job, number w = u ∧ held w = some job
  | .Ready _ _, _, _, _, hu => by simp [running] at hu
  | .Done _, _, _, _, hu => by simp [running] at hu
  | .Running _, _, ⟨w, job, hw, hj, _⟩, u, hu => by
    simp only [running, List.mem_singleton] at hu
    exact ⟨w, job, hu ▸ hw, hj⟩
  | .Seq (a, _), _, h, u, hu => by
    simp only [Means] at h
    obtain ⟨n, h, -⟩ := h
    exact h.holds u (by simpa [running] using hu)
  | .Par (a, b), _, h, u, hu => by
    simp only [Means] at h
    obtain ⟨n, k, hn, hk, -⟩ := h
    simp only [running, List.mem_append] at hu
    exact hu.elim (hn.holds u) (hk.holds u)

variable [DecidableEq W]

/-- What a worker holds matters only to a state that waits for it. -/
theorem Means.update {w : W} {j : Option (Job S T)} : ∀ {st : State S T E} {m},
    Means s blames number held st m → number w ∉ running st →
    Means s blames number (Function.update held w j) st m
  | .Ready _ _, _, h, _ => h
  | .Done _, _, h, _ => h
  | .Running _, _, ⟨v, job, hv, hj, hm⟩, hw => by
    have : v ≠ w := by rintro rfl; simp [running, hv] at hw
    exact ⟨v, job, hv, by rwa [Function.update_of_ne this], hm⟩
  | .Seq (a, _), _, h, hw => by
    simp only [Means] at h ⊢
    obtain ⟨n, h, hm⟩ := h
    exact ⟨n, h.update (by simpa [running] using hw), hm⟩
  | .Par (a, b), _, h, hw => by
    simp only [Means] at h ⊢
    simp only [running, List.mem_append, not_or] at hw
    obtain ⟨n, k, hn, hk, hm⟩ := h
    exact ⟨n, k, hn.update hw.1, hk.update hw.2, hm⟩

/-- Either nothing waits for a worker, or `take` hands out one more job. -/
theorem take_good {w : W} (idle : held w = none) : ∀ {st : State S T E} {m},
    Means s blames number held st m → Settled st →
    (State.take st (number w) = .ok (st, none) ∧ (running st = [] → ∃ o, st = .Done o)) ∨
    ∃ st' job, State.take st (number w) = .ok (st', some job) ∧
      Means s blames number (Function.update held w (some job)) st' m ∧
      (running st').Perm (number w :: running st) ∧ waiting st' + 1 = waiting st ∧
      Settled st' ∧ ∀ o, st' ≠ .Done o
  | .Ready p x, m, hm, _ =>
    .inr ⟨.Running (number w), ⟨p, x⟩, by rw [State.take.eq_def],
      ⟨w, _, rfl, Function.update_self .., hm⟩, by simp [running], by simp [waiting], trivial,
      by simp⟩
  | .Running u, _, _, _ => .inl ⟨by rw [State.take.eq_def], by simp [running]⟩
  | .Done o, _, _, _ => .inl ⟨by rw [State.take.eq_def], fun _ => ⟨o, rfl⟩⟩
  | .Seq (a, plan), m, hm, hs => by
    simp only [Means] at hm
    simp only [Settled] at hs
    obtain ⟨n, hn, hm⟩ := hm
    rw [State.take.eq_4]
    change (Std.bind (State.take a (number w)) _ = _ ∧ _) ∨
      ∃ _ _, Std.bind (State.take a (number w)) _ = _ ∧ _
    rcases take_good idle hn hs.1 with ⟨h, hr⟩ | ⟨a', job, h, hn', hp, hw, hs', hd⟩
    · refine .inl ⟨by rw [h, bind_ok, uncurry_apply_pair], fun hr' => ?_⟩
      obtain ⟨o, rfl⟩ := hr (by simpa [running] using hr')
      exact absurd rfl (hs.2 o)
    · refine .inr ⟨.Seq (a', plan), job, by rw [h, bind_ok, uncurry_apply_pair], ?_, ?_, ?_, ?_,
        by simp⟩
      · simp only [Means]; exact ⟨n, hn', hm⟩
      · simpa [running] using hp
      · simp only [waiting]; omega
      · simp only [Settled]; exact ⟨hs', hd⟩
  | .Par (a, b), m, hm, hs => by
    have fresh {st : State S T E} {m} (h : Means s blames number held st m) :
        number w ∉ running st := fun hu => by
      obtain ⟨v, job, hv, hj⟩ := h.holds _ hu
      simp [number.injective hv, idle] at hj
    simp only [Means] at hm
    simp only [Settled] at hs
    obtain ⟨n, k, hn, hk, hm⟩ := hm
    obtain ⟨ha, hb, hs⟩ := hs
    rw [State.take.eq_5]
    change (Std.bind (State.take a (number w)) _ = _ ∧ _) ∨
      ∃ _ _, Std.bind (State.take a (number w)) _ = _ ∧ _
    rcases take_good idle hn ha with ⟨h, hr⟩ | ⟨a', job, h, hn', hp, hw, ha', hd⟩
    · rcases take_good idle hk hb with ⟨h', hr'⟩ | ⟨b', job, h', hk', hp, hw, hb', hd⟩
      · refine .inl ⟨?_, fun hrs => ?_⟩
        · rw [h, bind_ok, uncurry_apply_pair]
          change Std.bind (State.take b (number w)) _ = _
          rw [h', bind_ok, uncurry_apply_pair]
        · simp only [running, List.append_eq_nil_iff] at hrs
          obtain ⟨o, rfl⟩ := hr hrs.1
          obtain ⟨u, rfl⟩ := hr' hrs.2
          exact (hs.elim (fun h => h o rfl) fun h => h.2 u rfl).elim
      · refine .inr ⟨.Par (a, b'), job, ?_, ?_, ?_, ?_, ?_, by simp⟩
        · rw [h, bind_ok, uncurry_apply_pair]
          change Std.bind (State.take b (number w)) _ = _
          rw [h', bind_ok, uncurry_apply_pair]
        · simp only [Means]; exact ⟨n, k, hn.update (fresh hn), hk', hm⟩
        · simp only [running]
          exact (hp.append_left _).trans List.perm_middle
        · simp only [waiting]; omega
        · simp only [Settled]; exact ⟨ha, hb', hs.imp_right fun h => ⟨h.1, hd⟩⟩
    · refine .inr ⟨.Par (a', b), job, ?_, ?_, ?_, ?_, ?_, by simp⟩
      · rw [h, bind_ok, uncurry_apply_pair]
        rfl
      · simp only [Means]; exact ⟨n, k, hn', hk.update (fresh hk), hm⟩
      · simp only [running]
        exact hp.append_right _
      · simp only [waiting]; omega
      · simp only [Settled]; exact ⟨ha', hb, .inl hd⟩

/-- An outcome that no node waits for changes nothing. -/
theorem complete_unused {u : Usize} {o : core.result.Result (Option (Value T)) E} :
    ∀ {st : State S T E}, Settled st → u ∉ running st → State.complete st u o = .ok (st, some o)
  | .Ready _ _, _, _ => by rw [State.complete.eq_def]
  | .Done _, _, _ => by rw [State.complete.eq_def]
  | .Running v, _, hu => by
    rw [State.complete.eq_def]
    simp only [running, List.mem_singleton] at hu
    exact ite_eq_right fun h => hu h.symm
  | .Seq (a, plan), hs, hu => by
    have hs' := hs
    simp only [Settled] at hs'
    rw [State.complete.eq_4]
    change Std.bind (State.complete a u o) _ = _
    rw [complete_unused hs'.1 (by simpa [running] using hu), bind_ok, uncurry_apply_pair,
      settle_id _ hs, bind_ok]
  | .Par (a, b), hs, hu => by
    have hs' := hs
    simp only [Settled] at hs'
    simp only [running, List.mem_append, not_or] at hu
    rw [State.complete.eq_5]
    change Std.bind (State.complete a u o) _ = _
    rw [complete_unused hs'.1 hu.1, bind_ok, uncurry_apply_pair]
    change Std.bind (State.complete b u o) _ = _
    rw [complete_unused hs'.2.1 hu.2, bind_ok, uncurry_apply_pair, settle_id _ hs, bind_ok]

/-- A reported outcome takes the place of the job it came from. -/
theorem complete_good {w : W} {job : Job S T} {o} (busy : held w = some job)
    (reported : Reports blames (Job.run s job) o) : ∀ {st : State S T E} {m},
    Means s blames number held st m → Settled st → (running st).Nodup → number w ∈ running st →
    ∃ r, State.complete st (number w) o = Std.bind r (fun st' => .ok (st', none)) ∧
      Good s blames number (Function.update held w none) ((running st).erase (number w))
        (waiting st) m r
  | .Ready _ _, _, _, _, _, hu => by simp [running] at hu
  | .Done _, _, _, _, _, hu => by simp [running] at hu
  | .Running v, m, hm, _, _, hu => by
    obtain ⟨v', job', rfl, hj, rfl⟩ := hm
    simp only [running, List.mem_singleton] at hu
    obtain rfl := number.injective hu
    obtain rfl : job = job' := by simpa [busy] using hj
    refine ⟨.ok (.Done o), ?_, _, rfl, reported, by simp [running], by simp [waiting], trivial⟩
    rw [State.complete.eq_def, bind_ok]
    exact ite_eq_left rfl
  | .Seq (a, plan), m, hm, hs, hd, hu => by
    simp only [Means] at hm
    simp only [Settled] at hs
    simp only [running] at hd hu
    obtain ⟨n, hn, rfl⟩ := hm
    obtain ⟨r, h, a', rfl, hn', hr, hw, ha⟩ := complete_good busy reported hn hs.1 hd hu
    refine ⟨State.settle (.Seq (a', plan)), ?_,
      (settle_seq (start_good plan) ha hn').mono (by simpa only [running] using hr)
        (by simp only [waiting]; omega)⟩
    rw [State.complete.eq_4]
    change Std.bind (State.complete a (number w) o) _ = _
    rw [h, bind_ok, bind_ok, uncurry_apply_pair]
  | .Par (a, b), m, hm, hs, hd, hu => by
    simp only [Means] at hm
    simp only [Settled] at hs
    simp only [running] at hd hu
    obtain ⟨n, k, hn, hk, rfl⟩ := hm
    obtain ⟨ha, hb, -⟩ := hs
    rw [State.complete.eq_5]
    change ∃ r, Std.bind (State.complete a (number w) o) _ = _ ∧ _
    by_cases hu' : number w ∈ running a
    · have hb' : number w ∉ running b := fun h => (List.nodup_append.mp hd).2.2 _ hu' _ h rfl
      obtain ⟨r, h, a', rfl, hn', hr, hw, ha⟩ :=
        complete_good busy reported hn ha (List.nodup_append.mp hd).1 hu'
      refine ⟨State.settle (.Par (a', b)), ?_,
        (settle_par ha hb hn' (hk.update hb')).mono ?_ (by simp only [waiting]; omega)⟩
      · rw [h, bind_ok, bind_ok, uncurry_apply_pair]
        change Std.bind (.ok (b, none)) _ = _
        rw [bind_ok, uncurry_apply_pair]
      · simp only [running, List.erase_append_left _ hu']
        exact hr.append (.refl _)
    · obtain ⟨r, h, b', rfl, hk', hr, hw, hb⟩ := complete_good busy reported hk hb
        (List.nodup_append.mp hd).2.1 ((List.mem_append.mp hu).resolve_left hu')
      refine ⟨State.settle (.Par (a, b')), ?_,
        (settle_par ha hb (hn.update hu') hk').mono ?_ (by simp only [waiting]; omega)⟩
      · rw [complete_unused ha hu', bind_ok, uncurry_apply_pair]
        change Std.bind (State.complete b (number w) o) _ = _
        rw [h, bind_ok, bind_ok, uncurry_apply_pair]
      · simp only [running, List.erase_append_right _ hu']
        exact (List.Sublist.refl _).append hr

/-! ## The machine keeps the invariant -/

/-- The invariant of a machine: what is left still means `r`. -/
structure Sound (s : Primitive S T) (blames : E → Error → Prop) (number : W ↪ Usize)
    (m : Machine W S T E) (r : Result (Option (Value T))) : Prop where
  means : Means s blames number m.held m.run r
  nodup : (running m.run).Nodup
  settled : Settled m.run

omit [DecidableEq W] in
theorem Good.sound {n : ℕ} {m : Result (Option (Value T))} {st : State S T E}
    (h : Good s blames number held [] n m (.ok st)) : Sound s blames number ⟨st, held⟩ m := by
  obtain ⟨_, h, hm, hr, -, hs⟩ := h
  obtain rfl := Result.ok_injective h
  exact ⟨hm, hr.nodup List.nodup_nil, hs⟩

omit [DecidableEq W] in
theorem run_new (E : Type) (p : Pipe S) (x : Value T) (workers : Usize) :
    ∃ st useful, Run.new E p x workers = .ok (st, useful) ∧
      (1 ≤ useful.val ∧ useful.val ≤ max 1 workers.val) ∧
      (workers.val ≤ 1 → st = .Ready p x) ∧
      ∀ (s : Primitive S T) (blames : E → Error → Prop) (number : W ↪ Usize) held,
        ∃ n, Good s blames number held [] n (Pipe.run s p x) (.ok st) := by
  unfold Run.new
  split
  · rename_i h
    refine ⟨_, _, rfl, by simp, fun _ => rfl, fun s blames number held => ⟨1, _, rfl, rfl, ?_⟩⟩
    simp [running, waiting, Settled]
  · rename_i h
    obtain ⟨plan, width, hp, -⟩ := split_exec (T := T) ⟨fun _ _ => .ok none⟩ p
    obtain ⟨st, hst, -⟩ := start_good (E := E) (s := ⟨fun _ _ => .ok none⟩)
      (blames := fun _ _ => True) (number := (⟨id, fun _ _ h => h⟩ : Usize ↪ Usize))
      (held := fun _ => none) plan x
    have good (s : Primitive S T) (blames : E → Error → Prop) (number : W ↪ Usize) held :
        ∃ n, Good s blames number held [] n (Pipe.run s p x) (.ok st) := by
      obtain ⟨plan', width', hp', hx⟩ := split_exec s p
      obtain ⟨rfl, rfl⟩ := Prod.mk.inj (Result.ok_injective (hp.symm.trans hp'))
      exact ⟨tasks plan, by rw [← hx, ← hst]; exact start_good plan x⟩
    have large : ¬ workers.val ≤ 1 := by scalar_tac
    rw [hp]
    change ∃ _ _, Std.bind (.ok (plan, width)) _ = _ ∧ _
    simp only [bind_ok, uncurry_apply_pair]
    split
    · simp only [bind_ok, hst]
      exact ⟨_, _, rfl, by simp, fun h => absurd h large, good⟩
    · split <;> simp only [bind_ok, hst] <;>
        exact ⟨_, _, rfl, by constructor <;> scalar_tac, fun h => absurd h large, good⟩

theorem run_take (run : Run S T E) (u : Usize) : Run.take run u = State.take run u := by
  unfold Run.take
  exact Std.bind_pure _

theorem run_complete {run st : State S T E} {u : Usize} {o unused}
    (h : State.complete run u o = .ok (st, unused)) : Run.complete run u o = .ok st := by
  unfold Run.complete
  rw [h, bind_ok, uncurry_apply_pair]

theorem finish_done {run : Run S T E} {o} (h : Run.finish run = .ok (some o)) :
    run = .Done o := by
  unfold Run.finish at h
  split at h <;> simp_all

/-- `take` succeeds. Without a job it changes nothing; it can only be without
    one if somebody works or the answer is known. -/
theorem Sound.take {m : Machine W S T E} {r} (h : Sound s blames number m r) {w}
    (idle : m.held w = none) :
    (Run.take m.run (number w) = .ok (m.run, none) ∧ (running m.run = [] → ∃ o, m.run = .Done o)) ∨
    ∃ st job, Run.take m.run (number w) = .ok (st, some job) ∧ waiting st + 1 = waiting m.run ∧
      Sound s blames number ⟨st, Function.update m.held w (some job)⟩ r := by
  rw [run_take]
  refine (take_good idle h.means h.settled).imp_right ?_
  rintro ⟨st, job, ht, hm, hp, hw, hs, -⟩
  refine ⟨st, job, ht, hw, hm, hp.nodup_iff.mpr (List.nodup_cons.mpr ⟨fun hu => ?_, h.nodup⟩), hs⟩
  obtain ⟨v, job, hv, hj⟩ := h.means.holds _ hu
  simp [number.injective hv, idle] at hj

/-- `complete` succeeds for a worker that holds a job. -/
theorem Sound.complete {m : Machine W S T E} {r} (h : Sound s blames number m r) {w job o}
    (busy : m.held w = some job) (reported : Reports blames (Job.run s job) o) :
    ∃ st, Run.complete m.run (number w) o = .ok st ∧ waiting st ≤ waiting m.run ∧
      Sound s blames number ⟨st, Function.update m.held w none⟩ r := by
  by_cases hu : number w ∈ running m.run
  · obtain ⟨_, hc, st, rfl, hm, hr, hw, hs⟩ :=
      complete_good busy reported h.means h.settled h.nodup hu
    exact ⟨st, run_complete (hc.trans (bind_ok _ _)), hw, hm, hr.nodup (h.nodup.erase _), hs⟩
  · exact ⟨m.run, run_complete (complete_unused h.settled hu), le_rfl, h.means.update hu,
      h.nodup, h.settled⟩

theorem Event.sound {m m' : Machine W S T E} {r} (e : Event number s blames m m')
    (h : Sound s blames number m r) : Sound s blames number m' r ∧
      ∃ w, (m.held w = none ∧ (m'.held w).isSome ∧ waiting m'.run + 1 = waiting m.run ∨
        (m.held w).isSome ∧ m'.held w = none ∧ waiting m'.run ≤ waiting m.run) ∧
        ∀ v ≠ w, m'.held v = m.held v := by
  cases e with
  | @take w job run idle taken =>
    rcases h.take idle with ⟨ht, -⟩ | ⟨st, job', ht, hw, h'⟩
    · simp [ht] at taken
    · obtain ⟨rfl, hj⟩ := Prod.mk.inj (Result.ok_injective (ht.symm.trans taken))
      obtain rfl := Option.some.inj hj
      exact ⟨h', w, .inl ⟨idle, by simp, hw⟩, fun v hv => Function.update_of_ne hv _ _⟩
  | @finish w job o run busy reported completed =>
    obtain ⟨st, hc, hw, h'⟩ := h.complete busy reported
    obtain rfl := Result.ok_injective (hc.symm.trans completed)
    exact ⟨h', w, .inr ⟨by simp [busy], by simp, hw⟩, fun v hv => Function.update_of_ne hv _ _⟩

/-! ## The laptop law -/

/-- The machine `m` can come up when `Run.new` plans pipeline `p` on input `x`
    and workers then take and finish tasks in some order. -/
def Reachable (number : W ↪ Usize) (s : Primitive S T) (blames : E → Error → Prop) (p : Pipe S)
    (x : Value T) (workers : Usize) (m : Machine W S T E) : Prop :=
  ∃ run useful, Run.new E p x workers = .ok (run, useful) ∧
    Relation.ReflTransGen (Event number s blames) ⟨run, fun _ => none⟩ m

variable {p : Pipe S} {x : Value T} {workers : Usize} {m : Machine W S T E}

theorem Reachable.sound (h : Reachable number s blames p x workers m) :
    Sound s blames number m (Pipe.run s p x) := by
  obtain ⟨run, useful, hn, h⟩ := h
  obtain ⟨st, _, hn', -, -, good⟩ := run_new (W := W) E p x workers
  obtain ⟨rfl, -⟩ := Prod.mk.inj (Result.ok_injective (hn'.symm.trans hn))
  obtain ⟨n, good⟩ := good s blames number (fun _ => none)
  induction h with
  | refl => exact good.sound
  | tail _ e ih => exact (e.sound ih).1

/-- **The laptop law.** Whatever the number of workers and the order in which
    they take and finish tasks, a known answer is the answer of `Pipe::run`:
    the same output, the same rejection, or a panic where it panics. -/
theorem laptop_law (h : Reachable number s blames p x workers m) {o}
    (known : Run.finish m.run = .ok (some o)) : Reports blames (Pipe.run s p x) o := by
  have hm := h.sound.means
  rwa [finish_done known] at hm

/-- Later events do not take a known answer back. -/
theorem answer_stays {m' : Machine W S T E} (h : Reachable number s blames p x workers m)
    (e : Event number s blames m m') {o} (known : Run.finish m.run = .ok (some o)) :
    Run.finish m'.run = .ok (some o) := by
  have hr := finish_done known
  cases e with
  | take idle taken =>
    rw [run_take, hr, State.take.eq_def] at taken
    simp at taken
  | @finish w _ outcome _ busy reported completed =>
    have same := run_complete (complete_unused (u := number w) (o := outcome) h.sound.settled
      (by simp [hr, running]))
    rw [Result.ok_injective (completed.symm.trans same), known]

/-- The scheduler itself never fails: an idle worker can always ask for a job,
    a busy one can always deliver, and an answer of "no job" changes nothing. -/
theorem scheduler_succeeds (h : Reachable number s blames p x workers m) (w : W) :
    (m.held w = none → ∃ run job, Run.take m.run (number w) = .ok (run, job) ∧
      (job = none → run = m.run)) ∧
    ∀ job o, m.held w = some job → Reports blames (Job.run s job) o →
      ∃ run, Run.complete m.run (number w) o = .ok run := by
  refine ⟨fun idle => ?_, fun job o busy reported => ?_⟩
  · rcases h.sound.take idle with ⟨ht, -⟩ | ⟨st, job, ht, -⟩
    · exact ⟨_, _, ht, fun _ => rfl⟩
    · exact ⟨_, _, ht, by simp⟩
  · obtain ⟨st, hc, -⟩ := h.sound.complete busy reported
    exact ⟨st, hc⟩

/-- `is_done` succeeds, and says whether `finish` has the answer. -/
theorem is_done_iff (run : Run S T E) :
    ∃ done, Run.is_done run = .ok done ∧ (done = true ↔ ∃ o, Run.finish run = .ok (some o)) := by
  cases run <;> exact ⟨_, rfl, by simp [Run.finish]⟩

/-- No deadlock: while the answer is unknown, some worker has a job, or every
    worker that asks gets one. -/
theorem never_stuck (h : Reachable number s blames p x workers m)
    (unknown : Run.finish m.run = .ok none) :
    (∃ w job, m.held w = some job) ∨
    ∀ w, ∃ run job, Run.take m.run (number w) = .ok (run, some job) := by
  by_cases hr : ∃ w job, m.held w = some job
  · exact .inl hr
  · refine .inr fun w => ?_
    rcases h.sound.take (w := w) (Option.eq_none_iff_forall_ne_some.mpr fun job hj => hr ⟨w, job, hj⟩)
      with ⟨-, ht⟩ | ⟨st, job, ht, -⟩
    · obtain ⟨o, ho⟩ := ht (List.eq_nil_iff_forall_not_mem.mpr fun u hu => by
        obtain ⟨v, job, -, hj⟩ := h.sound.means.holds u hu
        exact hr ⟨v, job, hj⟩)
      rw [ho, Run.finish] at unknown
      simp at unknown
    · exact ⟨st, job, ht⟩

/-- No livelock: every order of events comes to an end. -/
theorem schedules_end [Fintype W] (h : Reachable number s blames p x workers m) :
    Acc (fun b a => Event number s blames a b) m := by
  have sound := h.sound
  clear h
  generalize hn : 2 * waiting m.run + ∑ w, (if (m.held w).isSome then 1 else 0) = n
  induction n using Nat.strong_induction_on generalizing m with
  | _ n ih =>
    refine ⟨_, fun m' e => ?_⟩
    obtain ⟨sound', w, hw, hv⟩ := e.sound sound
    refine ih _ ?_ sound' rfl
    rw [← hn, ← Finset.add_sum_erase _ _ (Finset.mem_univ w),
      ← Finset.add_sum_erase (a := w) _ _ (Finset.mem_univ w),
      Finset.sum_congr rfl fun v hv' => by rw [hv v (Finset.ne_of_mem_erase hv')]]
    rcases hw with ⟨h, h', hw⟩ | ⟨h, h', hw⟩ <;> simp only [h, h'] <;> simp <;> omega

/-- Zero and one worker get the whole pipeline as their only job, so they do
    what `Pipe::run` does. The number of workers to start is between one and
    the number asked for. -/
theorem few_workers (E : Type) (p : Pipe S) (x : Value T) (workers u : Usize) :
    ∃ run useful, Run.new E p x workers = .ok (run, useful) ∧
      (1 ≤ useful.val ∧ useful.val ≤ max 1 workers.val) ∧
      (workers.val ≤ 1 → ∃ rest, Run.take run u = .ok (rest, some ⟨p, x⟩)) := by
  obtain ⟨st, useful, h, hu, h1, -⟩ := run_new (W := Usize) E p x workers
  refine ⟨st, useful, h, hu, fun hw => ⟨.Running u, ?_⟩⟩
  rw [run_take, h1 hw, State.take.eq_def]

theorem andThen_ne_div {A B : Type} {n : Result (Option A)} {k : A → Result (Option B)}
    (hn : n ≠ .div) (hk : ∀ a, k a ≠ .div) : andThen n k ≠ .div := by
  unfold andThen
  cases n with
  | ret o => cases o <;> simp [hk]
  | vis => simp
  | div => exact absurd rfl hn

theorem run_ne_div (ends : ∀ step (v : Value T), s.apply step v ≠ .div) :
    ∀ (p : Pipe S) x, Pipe.run s p x ≠ .div
  | .Id, x => by rw [Pipe.run.eq_def]; simp
  | .Step st, x => by rw [Pipe.run.eq_def]; exact ends st x
  | .Swap, x => by rw [Pipe.run.eq_def]; rcases x with _ | _ | ⟨x, y⟩ <;> exact ok_not_div
  | .Seq (p, q), x => by
    rw [run_seq]
    exact andThen_ne_div (run_ne_div ends p x) (run_ne_div ends q)
  | .Par (p, q), x => by
    rcases x with _ | _ | ⟨x, y⟩
    · rw [run_par_shape] <;> simp
    · rw [run_par_shape] <;> simp
    · rw [run_par]
      exact andThen_ne_div (run_ne_div ends p x) fun a =>
        andThen_ne_div (run_ne_div ends q y) fun b => ok_not_div

/-- If every step ends, by returning or by a panic that the executor can
    catch, then a schedule that cannot go on has the answer. -/
theorem last_event_answers [Nonempty W] (ends : ∀ step (v : Value T), s.apply step v ≠ .div)
    (caught : ∀ e, ∃ payload, blames payload e) (h : Reachable number s blames p x workers m)
    (last : ∀ m', ¬ Event number s blames m m') :
    ∃ o, Run.finish m.run = .ok (some o) ∧ Reports blames (Pipe.run s p x) o := by
  have idle : ∀ w, m.held w = none := fun w => by
    by_contra hw
    obtain ⟨job, hj⟩ := Option.ne_none_iff_exists'.mp hw
    have : ∃ o, Reports blames (Job.run s job) o := by
      have hd : Job.run s job ≠ .div := run_ne_div ends job.pipe job.input
      cases hr : Job.run s job with
      | ret v => exact ⟨.Ok v, rfl⟩
      | vis i k =>
        obtain ⟨e⟩ := i
        obtain ⟨payload, hb⟩ := caught e
        exact ⟨.Err payload, e, by rw [Result.fail_eq_vis]; congr; funext y; exact y.elim, hb⟩
      | div => exact absurd hr hd
    obtain ⟨o, ho⟩ := this
    obtain ⟨st, hc, -⟩ := h.sound.complete hj ho
    exact last _ (.finish hj ho hc)
  obtain ⟨w⟩ := ‹Nonempty W›
  rcases h.sound.take (idle w) with ⟨-, ht⟩ | ⟨st, job, ht, -⟩
  · obtain ⟨o, ho⟩ := ht (List.eq_nil_iff_forall_not_mem.mpr fun u hu => by
      obtain ⟨v, job, -, hj⟩ := h.sound.means.holds u hu
      simp [idle v] at hj)
    have known : Run.finish m.run = .ok (some o) := by rw [ho, Run.finish]
    exact ⟨o, known, laptop_law h known⟩
  · exact (last _ (.take (idle w) ht)).elim

/-- The laws above are not about nothing: some schedule reaches the answer. -/
theorem some_schedule_answers [Fintype W] [Nonempty W] (number : W ↪ Usize)
    (ends : ∀ step (v : Value T), s.apply step v ≠ .div)
    (caught : ∀ e, ∃ payload, blames payload e) (p : Pipe S) (x : Value T) (workers : Usize) :
    ∃ m : Machine W S T E, Reachable number s blames p x workers m ∧
      ∃ o, Run.finish m.run = .ok (some o) ∧ Reports blames (Pipe.run s p x) o := by
  have go (m : Machine W S T E) (last : Acc (fun b a => Event number s blames a b) m)
      (h : Reachable number s blames p x workers m) :
      ∃ m : Machine W S T E, Reachable number s blames p x workers m ∧
        ∃ o, Run.finish m.run = .ok (some o) ∧ Reports blames (Pipe.run s p x) o := by
    induction last with
    | intro m _ ih =>
      by_cases more : ∃ m', Event number s blames m m'
      · obtain ⟨m', e⟩ := more
        obtain ⟨run, useful, hn, path⟩ := h
        exact ih m' e ⟨run, useful, hn, path.tail e⟩
      · exact ⟨m, h, last_event_answers ends caught h fun m' e => more ⟨m', e⟩⟩
  obtain ⟨run, useful, hn, -⟩ := run_new (W := W) E p x workers
  have start : Reachable number s blames p x workers (⟨run, fun _ => none⟩ : Machine W S T E) :=
    ⟨run, useful, hn, .refl⟩
  exact go _ (schedules_end start) start

end Laptop
