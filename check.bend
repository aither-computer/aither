# The run-time checks of the whole project. Run: bend check.bend
#
# Each package that computes numbers has a check.bend. This file runs all
# of them. Add a line for each new package.

import Base
import ./core/check.bend as CoreCheck
import ./tensor/check.bend as TensorCheck
import ./frame/check.bend as FrameCheck
import ./learn/check.bend as LearnCheck
import ./track/check.bend as TrackCheck
import ./crypto/check.bend as CryptoCheck
import ./pg/check.bend as PgCheck
import ./http/check.bend as HttpCheck
import ./serve/check.bend as ServeCheck

def end(failed: U32) -> IO(Unit):
  IO.exit(U32.min(failed, 1))

def main() -> IO(Unit):
  do IO<Unit>:
    IO.print("core")
    core : U32 <- CoreCheck.run()
    IO.print("tensor")
    tensor : U32 <- TensorCheck.run()
    IO.print("frame")
    frame : U32 <- FrameCheck.run()
    IO.print("learn")
    learn : U32 <- LearnCheck.run()
    IO.print("track")
    track : U32 <- TrackCheck.run()
    IO.print("crypto")
    crypto : U32 <- CryptoCheck.run()
    IO.print("pg")
    pg : U32 <- PgCheck.run()
    IO.print("http")
    http : U32 <- HttpCheck.run()
    IO.print("serve")
    serve : U32 <- ServeCheck.run()
    end((core + tensor + frame + learn + track + crypto + pg + http + serve : U32))
