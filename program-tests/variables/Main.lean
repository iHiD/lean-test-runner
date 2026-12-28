import Maze

def sumTo (n : Nat) : Nat := Id.run do
  let mut total := 0
  for i in [1:n] do
    total := total + i
  return total

def walk (steps : Nat) : IO Nat := do
  for _ in [0:steps] do
    move
  return steps

def main : IO Unit := do
  let walked ← walk 2
  let some first := [walked, 3].head? | turnLeft
  let (a, b) := (sumTo 3, "done")
  IO.println s!"{first} {a} {b}"
