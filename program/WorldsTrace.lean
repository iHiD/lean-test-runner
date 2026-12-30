/-
Sends each line of Main.lean that runs as `@line_started`, and each variable that a line
sets as `@variable_changed`.

The image compiles this file once, with bin/precompile-program.sh, and bin/build-program.sh
imports it at the top of Interop.lean, so every file that uses a world sees the `macro_rules` below. With WORLDS_TRACE
set while Main.lean compiles, the macro rewrites each `do` block in Main.lean. Before each
step it puts a `dbg_trace` step with the step's line, and after each `let`, reassignment and
`for` it puts one that reports the variable. The student's own syntax is kept, so errors and
positions still point at the student's text.

A `dbg_trace` step becomes `dbgTrace msg fun _ => rest`, so the rest of the block depends on
it and the compiler keeps it, even in pure code such as `Id.run do`. bin/build-program.sh
compiles Main.c with `-Dlean_dbg_trace=worlds_dbg_trace`, which sends each message to
worlds_trace.c, and that file writes it to the calls pipe.
-/
namespace Worlds.Trace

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

-- worlds_trace.c sends a message that starts with this character, and prints any other
-- message as `dbg_trace` does, so a student's own `dbg_trace` still works.
def lineMsg (line : Nat) : String := s!"\x01@line_started\t{line}"

/-- Shows a value with `Repr`, or as `<value>` if its type has no `Repr`. -/
class Show (α : Sort u) where
  fmt : α → String

instance (priority := low) [Repr α] : Show α := ⟨fun a => (repr a).pretty 1000⟩
instance (priority := low - 1) : Show α := ⟨fun _ => "<value>"⟩

/-- Whether worlds_trace.c has stopped sending lines. It takes the offset so that the compiler
can't compute it once and keep the answer. -/
@[extern "worlds_trace_stopped"] opaque stopped (offset : @& Nat) : Bool

-- Once the line limit is reached, values are no longer formatted, so a long loop stays fast.
@[noinline] def varMsg [Show α] (offset line : Nat) (name : String) (value : α) : String :=
  if stopped offset then "\x01" else s!"\x01@variable_changed\t{line}\t{name}\t{escape (Show.fmt value)}"

/-- Whether the build asked for tracing. The macro runs inside the compiler, which can read
the environment, so a plain build of the same files gives the student's own errors. -/
private unsafe def tracingImpl (_ : Unit) : Bool :=
  unsafeBaseIO do return (← IO.getEnv "WORLDS_TRACE").isSome

@[implemented_by tracingImpl] private opaque tracing : Unit → Bool

syntax (name := marker) "worlds_trace_marker%" : term
macro_rules | `(worlds_trace_marker%) => `(pure ())

open Lean

private def offsetOf? (stx : Syntax) : Option Nat := stx.getPos?.map (·.byteIdx)

-- The text of the file that a piece of syntax was read from.
private partial def sourceOf? (stx : Syntax) : Option String :=
  match stx.getHeadInfo with
  | .original leading .. => some leading.str
  | _ => stx.getArgs.findSome? sourceOf?

private def isMarked (items : Array Syntax) : Bool :=
  items.any fun item => item[0].isOfKind `Lean.Parser.Term.doExpr && item[0][0].isOfKind ``marker

-- Names a pattern binds, for the shapes a student writes: `x`, `(a, b)`, `⟨a, b⟩` and `some y`.
-- Any other pattern reports nothing, because a name in it could be a constructor.
private partial def patternNames (pat : Syntax) : Array Syntax :=
  if pat.isIdent then
    let name := pat.getId
    if (name matches .str .anonymous _) && !["none", "true", "false", "nil"].contains name.toString then #[pat] else #[]
  else if pat.isOfKind `Lean.Parser.Term.tuple || pat.isOfKind `Lean.Parser.Term.anonymousCtor
      || pat.isOfKind `Lean.Parser.Term.paren then
    pat.getArgs.foldl (fun names arg => names ++ argNames arg) #[]
  else if pat.isOfKind `Lean.Parser.Term.app then
    argNames pat[1]
  else #[]
where
  argNames (arg : Syntax) : Array Syntax :=
    if arg.isIdent then patternNames arg
    else if arg.isOfKind nullKind then arg.getArgs.foldl (fun names a => names ++ argNames a) #[]
    else if arg.isAtom then #[]
    else patternNames arg

-- The names a step binds or sets.
private def boundNames (elem : Syntax) : Array Syntax :=
  let decl := elem.getArgs.find? fun arg =>
    arg.isOfKind `Lean.Parser.Term.letDecl || arg.isOfKind `Lean.Parser.Term.doIdDecl
      || arg.isOfKind `Lean.Parser.Term.doPatDecl || arg.isOfKind `Lean.Parser.Term.letIdDeclNoBinders
  match decl with
  | none => #[]
  | some decl =>
    let decl := if decl.isOfKind `Lean.Parser.Term.letDecl then decl[0] else decl
    if decl.isOfKind `Lean.Parser.Term.letIdDecl || decl.isOfKind `Lean.Parser.Term.letIdDeclNoBinders then
      -- `let f (n : Nat) := ...` defines a function, which has nothing to show.
      if decl.isOfKind `Lean.Parser.Term.letIdDecl && decl[1].getNumArgs > 0 then #[]
      else patternNames decl[0][0]
    else if decl.isOfKind `Lean.Parser.Term.doIdDecl then patternNames decl[0]
    else if decl.isOfKind `Lean.Parser.Term.letPatDecl || decl.isOfKind `Lean.Parser.Term.doPatDecl then
      patternNames decl[0]
    else #[]

private def isBinding (elem : Syntax) : Bool :=
  [`Lean.Parser.Term.doLet, `Lean.Parser.Term.doLetArrow, `Lean.Parser.Term.doReassign,
   `Lean.Parser.Term.doReassignArrow].contains elem.getKind

private def item (elem : Syntax) : Syntax := mkNode `Lean.Parser.Term.doSeqItem #[elem, mkNullNode]

private def lineItem (starts : Array Nat) (offset : Nat) : MacroM Syntax := do
  return item (← `(doElem| dbg_trace "{Worlds.Trace.lineMsg $(quote (lineOf starts offset))}"))

private def varItems (starts : Array Nat) (offset : Nat) (names : Array Syntax) : MacroM (Array Syntax) :=
  names.mapM fun id => do
    let name := quote id.getId.toString
    let line := quote (lineOf starts offset)
    return item (← `(doElem| dbg_trace "{Worlds.Trace.varMsg $(quote offset) $line $name $(⟨id⟩)}"))

private def seqItems (seq : Syntax) : Array Syntax :=
  if seq.isOfKind `Lean.Parser.Term.doSeqIndent then seq[0].getArgs else seq[1].getArgs

private def withSeqItems (seq : Syntax) (items : Array Syntax) : Syntax :=
  if seq.isOfKind `Lean.Parser.Term.doSeqIndent then seq.setArg 0 (mkNullNode items)
  else seq.setArg 1 (mkNullNode items)

private def isSeq (stx : Syntax) : Bool :=
  stx.isOfKind `Lean.Parser.Term.doSeqIndent || stx.isOfKind `Lean.Parser.Term.doSeqBracketed

mutual
private partial def instrumentSeq (starts : Array Nat) (items : Array Syntax) : MacroM (Array Syntax) := do
  let mut out := #[]
  for it in items do
    let elem := it[0]
    let instrumented ← instrumentElem starts elem
    match offsetOf? elem with
    | none => out := out.push (it.setArg 0 instrumented)
    | some offset =>
      out := out.push (← lineItem starts offset)
      out := out.push (it.setArg 0 instrumented)
      if isBinding elem then
        out := out ++ (← varItems starts offset (boundNames elem))
  return out

private partial def instrumentElem (starts : Array Nat) (stx : Syntax) : MacroM Syntax := do
  -- A nested `do` term gets its own expansion.
  if stx.isOfKind `Lean.Parser.Term.do then return stx
  if isSeq stx then
    return withSeqItems stx (← instrumentSeq starts (seqItems stx))
  if stx.isOfKind `Lean.Parser.Term.doLetElse then
    -- The steps after `let some y := e | alt` are inside this step, so the report of `y`
    -- goes first in them.
    let stx ← stx.getArgs.size.foldM (init := stx) fun i _ acc => do
      return acc.setArg i (← instrumentElem starts acc[i])
    let rest := stx[stx.getNumArgs - 1]
    if let some offset := offsetOf? stx then
      if rest.getNumArgs > 0 && isSeq rest[0] then
        let vars ← varItems starts offset (patternNames stx[3])
        return stx.setArg (stx.getNumArgs - 1)
          (rest.setArg 0 (withSeqItems rest[0] (vars ++ seqItems rest[0])))
    return stx
  if stx.isOfKind `Lean.Parser.Term.doFor then
    -- Each pass of a `for` reports its variable on the `for` line.
    let stx ← stx.getArgs.size.foldM (init := stx) fun i _ acc => do
      return acc.setArg i (← instrumentElem starts acc[i])
    let body := stx[stx.getNumArgs - 1]
    if let some offset := offsetOf? stx then
      if isSeq body then
        let names := stx[1].getArgs.foldl (fun names decl => names ++ patternNames decl[1]) #[]
        return stx.setArg (stx.getNumArgs - 1) (withSeqItems body ((← varItems starts offset names) ++ seqItems body))
    return stx
  match stx with
  | .node info kind args => return .node info kind (← args.mapM (instrumentElem starts))
  | _ => return stx
end

macro_rules
  | `(do $seq:doSeq) => do
    if !tracing () || (← read).quotContext.getRoot != `Main then Macro.throwUnsupported
    let items := seqItems seq.raw
    if isMarked items then Macro.throwUnsupported
    -- Lean keeps the whole text of Main.lean with each token it read, so the macro finds each
    -- step's line while Main.lean compiles, and this file doesn't depend on Main.lean.
    let some source := sourceOf? (← getRef) | Macro.throwUnsupported
    let instrumented ← instrumentElem (lineStarts source) seq.raw
    let marker ← `(doElem| worlds_trace_marker%)
    let newSeq := mkNode `Lean.Parser.Term.doSeqIndent #[mkNullNode (#[item marker] ++ seqItems instrumented)]
    let doTerm : Term := ⟨mkNode `Lean.Parser.Term.do #[mkAtom "do", newSeq]⟩
    `($doTerm)

end Worlds.Trace
