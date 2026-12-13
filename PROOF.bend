# The proof gate of the whole project. Run: bend PROOF.bend
#
# Each package has its own LAWS.bend and PROOF.bend. This file imports the
# proofs of all packages, so one command checks all of them. Add a line for
# each new package.

import Base
import ./notebook/PROOF.bend as NotebookProof
import ./tensor/PROOF.bend as TensorProof
import ./frame/PROOF.bend as FrameProof
import ./learn/PROOF.bend as LearnProof
import ./track/PROOF.bend as TrackProof
import ./crypto/PROOF.bend as CryptoProof
import ./pg/PROOF.bend as PgProof
import ./http/PROOF.bend as HttpProof
import ./serve/PROOF.bend as ServeProof
import ./core/PROOF.bend as CoreProof
import ./build/PROOF.bend as BuildProof
