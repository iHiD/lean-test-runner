import Maze

def main : IO Unit := do
  move
  turnLeft
  if ← canMove then
    move
  IO.println "Finished"
