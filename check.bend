# The run-time checks of the whole project. Run: bend check.bend
#
# Each package that computes numbers has a check.bend. This file runs all
# of them. Add a line for each new package.

import Base
import ./tensor/check.bend as TensorCheck

def end(failed: U32) -> IO(Unit):
  IO.exit(U32.min(failed, 1))

def main() -> IO(Unit):
  do IO<Unit>:
    IO.print("tensor")
    failed : U32 <- TensorCheck.run()
    end(failed)
