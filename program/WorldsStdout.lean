/-
Sends each print in Main.lean on the calls pipe as `@stdout_written`, with the print's line.

The image compiles this file once, with bin/precompile-program.sh, and bin/build-program.sh
imports it at the top of Interop.lean, so every file that uses a world sees the macro below. While Main.lean compiles,
the macro turns each `IO.println x` and `IO.print x` in it into `Worlds.Stdout.println <line> x`,
where the line is the line of the print in Main.lean. Lean knows that place when it
compiles, so a print on a line that a call has just returned into still names its own line.
Other prints, such as `(← IO.getStdout).putStrLn`, go to the output as before, with no line.
-/
namespace Worlds.Stdout

-- The byte offset where each line of a file starts.
private def lineStarts (source : String) : Array Nat := Id.run do
  let mut starts := #[0]
  let bytes := source.toUTF8
  for i in [0:bytes.size] do
    if bytes[i]! == 10 then
      starts := starts.push (i + 1)
  return starts

private def lineOf (lineStarts : Array Nat) (offset : Nat) : Nat := Id.run do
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

private def write (line : Nat) (text : String) : IO Unit := do
  match ← pipe with
  | some handle =>
    (← IO.getStdout).flush
    handle.putStr s!"@stdout_written\t{line}\t{escape text}\n"
    handle.flush
  | none => IO.print text

def print [ToString α] (line : Nat) (value : α) : IO Unit := write line (toString value)
def println [ToString α] (line : Nat) (value : α) : IO Unit := write line (toString value ++ "\n")

open Lean in
macro_rules
  | `($f:ident $args*) => do
    if (← read).quotContext.getRoot != `Main then Macro.throwUnsupported
    -- Lean keeps the whole text of Main.lean with each token it read, so the macro finds the
    -- print's line while Main.lean compiles, and this file doesn't depend on Main.lean.
    let .original leading offset .. := f.raw.getHeadInfo | Macro.throwUnsupported
    if f.getId != `IO.println && f.getId != `IO.print then Macro.throwUnsupported
    let line := quote (lineOf (lineStarts leading.str) offset.byteIdx)
    match f.getId with
    | `IO.println => `(Worlds.Stdout.println $line $args*)
    | `IO.print => `(Worlds.Stdout.print $line $args*)
    | _ => Macro.throwUnsupported

end Worlds.Stdout
