# The proofs of the core package. Run: bend core/PROOF.bend
#
# Each module of core has its own LAWS.bend and PROOF.bend. This file
# imports the proofs of each module, so one command checks all of them.

import Base
import ./lemmas/PROOF.bend as LemmasProof
