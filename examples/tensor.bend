# %% [markdown]
# # Tensors
#
# The `tensor` package gives arrays of `F32` with a shape. This notebook
# imports it with a path that starts at the directory of the notebook.
#
# Print a tensor from a `main` that is an `IO`. A `main` that is a value is
# computed by the checker, and the checker does not compute `F32`
# arithmetic.

# %%
import ../tensor/tensor.bend as T

def a() -> T.Try(T.Tensor):
  T.Tensor.matrix([[1.0, 2.0, 3.0], [4.0, 5.0, 6.0]])

def main() -> IO(Unit):
  IO.print(T.Try.show(a()))

# %% [markdown]
# ## The matrix product
#
# `Try` is a monad. The block stops at the first error. A value that the
# block uses two times needs a `+`.

# %%
def product() -> T.Try(T.Tensor):
  do T.Try<T.Tensor>:
    +x : T.Tensor <- a()
    y : T.Tensor <- T.Tensor.transpose(x)
    T.Tensor.matmul(x, y)

def main() -> IO(Unit):
  IO.print(T.Try.show(product()))

# %% [markdown]
# ## Shapes that do not fit
#
# The product of a 2 by 3 matrix with itself is not defined. The result is
# an error that names the operation and the two shapes.

# %%
def wrong() -> T.Try(T.Tensor):
  do T.Try<T.Tensor>:
    +x : T.Tensor <- a()
    T.Tensor.matmul(x, x)

def main() -> IO(Unit):
  IO.print(T.Try.show(wrong()))
