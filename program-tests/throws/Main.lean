import Maze

def main : IO Unit := do
  move
  throw (IO.userError "boom")
