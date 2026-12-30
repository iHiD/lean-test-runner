import Maze

def greet (name : String) : IO String := do
  IO.println s!"greeting {name}"
  return s!"Hello, {name}"

def main : IO Unit := do
  move
  IO.println (← greet "Bob")
  IO.print "no newline\ttab"
  "piped" |> IO.println
  IO.println <| 42
  (← IO.getStdout).putStrLn "direct"
  turnLeft
