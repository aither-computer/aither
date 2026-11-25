# %% [markdown]
# # Aither Notebook
#
# A notebook for **Bend**, written in Bend. Each code cell is Bend code.
# A cell can use the defs of the cells above it.
#
# - **Shift+Enter** runs a cell and moves to the next one.
# - **Ctrl+Enter** runs a cell. **Ctrl+S** saves the notebook.
# - Double-click a text cell to edit it.

# %% [markdown]
# ## Types and functions
#
# A cell with no `main` only checks. A cell with a `main` shows its value.

# %%
type Shape is Data:
  Circle{r: U32}
  Square{s: U32}

def area(x: Shape) -> U32:
  match x:
    case Circle{+r}:
      (3 * r * r : U32)
    case Square{+s}:
      (s * s : U32)

# %%
def main() -> U32:
  area(Square{5})

# %% [markdown]
# ## Parallel calls
#
# The two calls of `pow2` in one statement run at the same time.

# %%
def pow2(+n: Nat) -> U32:
  match n:
    case 0n:
      1
    case 1n+p:
      a b = pow2(p) pow2(p)
      (a + b : U32)

def main() -> IO(Unit):
  do IO<Unit>:
    IO.print("2^16 = " ++ U32.show(pow2(16n)))
    IO.print("area = " ++ U32.show(area(Circle{2})))

# %% [markdown]
# ## Laws and proofs
#
# A law is a claim. Its def is the proof. Bend checks it when the cell runs.

# %%
law add_zero:
  for x: Nat
  {Nat.add(x, 0n) == x : Nat}

def add_zero(x):
  match x:
    case 0n:
      {==}
    case 1n+p:
      %add_zero(p) : {1n+Nat.add(p, 0n) == 1n+_ : Nat}
      {==}
