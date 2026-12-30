import Std.Sync.Mutex

namespace Interop

/-- The place in `Main.lean` where the student's code names one of a world's functions. -/
structure Caller where
  offset : Nat

syntax (name := callerHere) "interop_caller%" : term

-- A macro has no file to read, so it can only give the place as a count of bytes from the start of the file.
@[macro callerHere] def expandCallerHere : Lean.Macro := fun stx =>
  let offset := (stx.getPos?.map (·.byteIdx)).getD 0
  `(Interop.Caller.mk $(Lean.Syntax.mkNumLit (toString offset)))

private def source : String := include_str "Main.lean"

private def Caller.line (caller : Caller) : Nat :=
  (source.toUTF8.extract 0 caller.offset).foldl (fun line byte => if byte == 10 then line + 1 else line) 1

private structure Pipes where
  calls : IO.FS.Handle
  replies : IO.FS.Handle

-- IO.Process.exit throws nothing, so no `try` in the student's code can catch it.
private def stop {α : Type} (code : UInt8) : IO α := do
  (← IO.getStdout).flush
  IO.Process.exit code

private def send (pipes : Pipes) (name : String) (line : Nat) (args : List String) : IO String := do
  try
    pipes.calls.putStrLn ("\t".intercalate (name :: toString line :: args))
    pipes.calls.flush
    let reply := (← pipes.replies.getLine).trimAsciiEnd.toString
    if reply == "ok" then return ""
    if reply.startsWith "ok\t" then return (reply.drop 3).toString
    if reply == "done" || reply.startsWith "done\t" then stop 0
    stop 1
  catch _ => stop 1

-- With no pipes the code is running in the compiler, from an `#eval`, or outside a scenario.
-- This is an ordinary error, so the compiler reports it on the line of the `#eval`.
private def pipePath (name : String) : IO String := do
  let some path ← IO.getEnv name
    | throw (IO.userError "A world's functions only work while a scenario is running.")
  return path

private def connect : IO Pipes := do
  let callsPath ← pipePath "INTEROP_CALLS"
  let repliesPath ← pipePath "INTEROP_REPLIES"
  try
    let pipes : Pipes := {
      calls := ← IO.FS.Handle.mk callsPath .write
      replies := ← IO.FS.Handle.mk repliesPath .read
    }
    let _ ← send pipes "program_started" 0 []
    return pipes
  catch _ => stop 1

-- Lean runs an `initialize` in the compiler too, each time a file imports this one, so the pipes open on the first call.
private initialize connection : Std.Mutex (Option Pipes) ← Std.Mutex.new none

/-- Sends a call and returns the reply's value. -/
def exec (name : String) (caller : Caller) (args : List String) : IO String :=
  connection.atomically do
    let pipes ← match ← get with
      | some pipes => pure pipes
      | none => do
        let pipes ← connect
        set (some pipes)
        pure pipes
    send pipes name caller.line args

end Interop
