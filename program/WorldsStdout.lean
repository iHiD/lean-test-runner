/-
Sends each print in Main.lean on the calls pipe as `@stdout_written`, with the print's line.

bin/build-program.sh puts this file next to the student's files and imports it at the top of
Interop.lean, so every file that uses a world sees the macro below. While Main.lean compiles,
the macro turns each `IO.println x` and `IO.print x` in it into `Worlds.Stdout.println <offset> x`,
where the offset is the place of the print in Main.lean. Lean knows that place when it
compiles, so a print on a line that a call has just returned into still names its own line.
Other prints, such as `(← IO.getStdout).putStrLn`, go to the output as before, with no line.
-/
namespace Worlds.Stdout

private def source : String := include_str "Main.lean"

-- The byte offset where each line of Main.lean starts.
private def lineStarts : Array Nat := Id.run do
  let mut starts := #[0]
  let bytes := source.toUTF8
  for i in [0:bytes.size] do
    if bytes[i]! == 10 then
      starts := starts.push (i + 1)
  return starts

private def lineOf (offset : Nat) : Nat := Id.run do
  let mut low := 0
  let mut high := lineStarts.size
  -- The line is the last one that starts at or before the offset.
  while low + 1 < high do
    let middle := (low + high) / 2
    if lineStarts[middle]! ≤ offset then low := middle else high := middle
  return low + 1

private def escape (s : String) : String :=
  s.replace "\\" "\\\\" |>.replace "\t" "\\t" |>.replace "\n" "\\n" |>.replace "\r" "\\r"

-- Lean runs an `initialize` in the compiler too, so the pipe opens on the first print.
private initialize calls : IO.Ref (Option (Option IO.FS.Handle)) ← IO.mkRef none

private def pipe : IO (Option IO.FS.Handle) := do
  if let some handle := ← calls.get then return handle
  let handle ← match ← IO.getEnv "INTEROP_CALLS" with
    | some path => (some <$> IO.FS.Handle.mk path .write) <|> pure none
    | none => pure none
  calls.set (some handle)
  return handle

private def write (offset : Nat) (text : String) : IO Unit := do
  match ← pipe with
  | some handle =>
    (← IO.getStdout).flush
    handle.putStr s!"@stdout_written\t{lineOf offset}\t{escape text}\n"
    handle.flush
  | none => IO.print text

def print [ToString α] (offset : Nat) (value : α) : IO Unit := write offset (toString value)
def println [ToString α] (offset : Nat) (value : α) : IO Unit := write offset (toString value ++ "\n")

open Lean in
macro_rules
  | `($f:ident $args*) => do
    if (← read).quotContext.getRoot != `Main then Macro.throwUnsupported
    let some offset := f.raw.getPos? | Macro.throwUnsupported
    let offset := quote offset.byteIdx
    match f.getId with
    | `IO.println => `(Worlds.Stdout.println $offset $args*)
    | `IO.print => `(Worlds.Stdout.print $offset $args*)
    | _ => Macro.throwUnsupported

end Worlds.Stdout
