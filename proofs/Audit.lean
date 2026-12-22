import Lean

/- `lean --run Audit.lean Laws ...` prints the axioms under every theorem of
   the compiled files it is given. It fails if a theorem or definition there
   depends on anything but the three axioms of Lean's own library, so on
   `sorry`, on `native_decide`, on an axiom of ours, or on a Rust function that
   Aeneas could not translate and left as an axiom. -/
open Lean

def allowed : List Name := [``propext, ``Classical.choice, ``Quot.sound]

def audit (env : Environment) (file : Name) : CoreM Bool := do
  let some index := env.getModuleIdx? file | throwError "{file} is not imported"
  let mut theorems := 0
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
      theorems := theorems + 1
      IO.println s!"{file}: {privateToUserName name} {axioms}"
  if theorems == 0 then
    IO.eprintln s!"{file} has no theorem"
  return sound && theorems != 0

def main (args : List String) : IO UInt32 := do
  initSearchPath (← findSysroot)
  let files := args.map String.toName
  if files.isEmpty then throw <| IO.userError "name the files to audit"
  let env ← importModules (files.toArray.map ({ module := · })) {}
  let results ← (files.mapM (audit env)).toIO' { fileName := "", fileMap := default } { env }
  return if results.all id then 0 else 1
