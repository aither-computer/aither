import Lean

/- `lean --run Audit.lean Laws ...` prints the axioms under every theorem of
   the compiled files it is given. It fails if a theorem or definition there
   depends on anything but the three axioms of Lean's own library, so on
   `sorry`, on `native_decide`, on an axiom of ours, or on a Rust function that
   Aeneas could not translate and left as an axiom.

   It also fails if a main theorem listed below is gone. A name says nothing
   about the statement, so review a change to one of these statements. -/
open Lean

def allowed : List Name := [``propext, ``Classical.choice, ``Quot.sound]

/-- The main theorems of each laws file. -/
def required : List (Name × List Name) := [
  (`Laws, [
    `Pipeline.id_seq, `Pipeline.seq_id, `Pipeline.seq_assoc, `Pipeline.par_id,
    `Pipeline.interchange, `Pipeline.symmetry, `Pipeline.swap_natural,
    `Pipeline.associate_natural, `Pipeline.left_natural, `Pipeline.right_natural,
    `Pipeline.triangle, `Pipeline.pentagon, `Pipeline.hexagon, `Pipeline.hexagon_reverse]),
  (`PlanLaws, [
    `Laptop.laptop_law, `Laptop.answer_stays, `Laptop.scheduler_succeeds,
    `Laptop.is_done_iff, `Laptop.never_stuck, `Laptop.schedules_end, `Laptop.few_workers,
    `Laptop.last_event_answers, `Laptop.some_schedule_answers]),
  (`WireLaws, [
    `Wire.decode_encode, `Wire.encode_decode, `Wire.encode_total, `Wire.decode_total,
    `Wire.encode_injective, `Wire.key_injective, `Wire.equal_keys, `Wire.run_eq,
    `Wire.run_collision, `Wire.lookup_saved])]

def audit (env : Environment) (file : Name) : CoreM Bool := do
  let some index := env.getModuleIdx? file | throwError "{file} is not imported"
  let mut sound := true
  for name in env.header.moduleData[index]!.constNames do
    let axioms := (← collectAxioms name).toList
    let foreign := axioms.filter (!allowed.contains ·)
    unless foreign.isEmpty do
      sound := false
      IO.eprintln s!"{file}: {name} depends on {foreign}"
    -- Lean adds equations of the extracted functions, below `aither`.
    if (env.find? name matches some (.thmInfo _)) && !name.isInternalDetail
        && !(`aither).isPrefixOf name then
      IO.println s!"{file}: {privateToUserName name} {axioms}"
  let some (_, main) := required.find? (·.1 == file) | throwError "list the main theorems of {file}"
  for name in main do
    unless env.getModuleIdxFor? name == some index && (env.find? name matches some (.thmInfo _)) do
      sound := false
      IO.eprintln s!"{file} has no theorem {name}"
  return sound

def main (args : List String) : IO UInt32 := do
  initSearchPath (← findSysroot)
  let files := args.map String.toName
  if files.isEmpty then throw <| IO.userError "name the files to audit"
  let env ← importModules (files.toArray.map ({ module := · })) {}
  let results ← (files.mapM (audit env)).toIO' { fileName := "", fileMap := default } { env }
  return if results.all id then 0 else 1
