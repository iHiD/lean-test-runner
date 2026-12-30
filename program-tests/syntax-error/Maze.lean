import Interop

-- Lean fills in `caller` where the student's code names the function, so each call carries its line.

def move (caller : Interop.Caller := by exact interop_caller%) : IO Unit :=
  discard <| Interop.exec "move" caller []

def turnLeft (caller : Interop.Caller := by exact interop_caller%) : IO Unit :=
  discard <| Interop.exec "turn_left" caller []

def turnRight (caller : Interop.Caller := by exact interop_caller%) : IO Unit :=
  discard <| Interop.exec "turn_right" caller []

def canMove (caller : Interop.Caller := by exact interop_caller%) : IO Bool :=
  (· == "true") <$> Interop.exec "can_move" caller []

def canTurnLeft (caller : Interop.Caller := by exact interop_caller%) : IO Bool :=
  (· == "true") <$> Interop.exec "can_turn_left" caller []

def canTurnRight (caller : Interop.Caller := by exact interop_caller%) : IO Bool :=
  (· == "true") <$> Interop.exec "can_turn_right" caller []
