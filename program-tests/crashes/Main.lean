import Maze

def check (steps : Nat) : Nat :=
  if steps > 3 then panic! "too far" else steps

def main (args : List String) : IO Unit := do
  move
  IO.println (check (5 + args.length))
  move
