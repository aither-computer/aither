//! Pipelines are data. A planner can inspect them without running the steps.
//!
//! `Par` acts on a pair of independent inputs, not two copies of one input.
//! Its reference interpreter runs the left branch first. The laws apply to
//! pure, terminating steps; a shape mismatch or rejected input returns `None`.

#![no_std]

extern crate alloc;

use alloc::boxed::Box;

/// The unit, an application payload, or an ordered product of values.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Value<T> {
    /// The empty product, carrying no data.
    Unit,
    /// A single application payload.
    Leaf(T),
    /// Independent values, which may themselves be products.
    Pair(Box<(Self, Self)>),
}

impl<T> Value<T> {
    /// Package two values for parallel processing.
    pub fn pair(left: Self, right: Self) -> Self {
        Self::Pair(Box::new((left, right)))
    }
}

/// The application supplies the semantics of its primitive steps.
/// Implementations should depend only on the step and its input.
pub trait Primitive<T> {
    /// Transform the input, or reject it by returning `None`.
    fn apply(&self, input: Value<T>) -> Option<Value<T>>;
}

/// Optional structural steps for pipelines that change product grouping.
/// Wrap application steps in `Apply` to mix them with these operations.
/// To remove a unit on the right, use `Swap` followed by `DropUnit`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Op<S> {
    /// An application step.
    Apply(S),
    /// Change `((a, b), c)` into `(a, (b, c))`.
    Associate,
    /// Change `(a, (b, c))` into `((a, b), c)`.
    Unassociate,
    /// Change `a` into `(Unit, a)`.
    AddUnit,
    /// Change `(Unit, a)` into `a`.
    DropUnit,
}

impl<S: Primitive<T>, T> Primitive<T> for Op<S> {
    fn apply(&self, input: Value<T>) -> Option<Value<T>> {
        match self {
            Self::Apply(step) => step.apply(input),
            Self::AddUnit => Some(Value::pair(Value::Unit, input)),
            Self::DropUnit => match input {
                Value::Pair(pair) if matches!(pair.0, Value::Unit) => Some(pair.1),
                _ => None,
            },
            Self::Associate => {
                let Value::Pair(mut outer) = input else {
                    return None;
                };
                let Value::Pair(mut inner) = outer.0 else {
                    return None;
                };
                let first = inner.0;
                *inner = (inner.1, outer.1);
                *outer = (first, Value::Pair(inner));
                Some(Value::Pair(outer))
            }
            Self::Unassociate => {
                let Value::Pair(mut outer) = input else {
                    return None;
                };
                let Value::Pair(mut inner) = outer.1 else {
                    return None;
                };
                let last = inner.1;
                *inner = (outer.0, inner.0);
                *outer = (Value::Pair(inner), last);
                Some(Value::Pair(outer))
            }
        }
    }
}

/// A tree of primitive steps and structural operations.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Pipe<S> {
    /// Pass the input through unchanged.
    Id,
    /// Apply an application-defined operation.
    Step(S),
    /// Run the first pipeline, then the second on its output.
    Seq(Box<(Self, Self)>),
    /// Transform the two components of a pair independently.
    Par(Box<(Self, Self)>),
    /// Exchange the components of a pair.
    Swap,
}

impl<S> Pipe<S> {
    /// Feed this pipeline's output into `next`.
    pub fn then(self, next: Self) -> Self {
        Self::Seq(Box::new((self, next)))
    }

    /// Pair this pipeline with an independent pipeline on the right.
    pub fn par(self, right: Self) -> Self {
        Self::Par(Box::new((self, right)))
    }

    /// Interpret the pipeline, reusing the input's pair storage. Both `Swap`
    /// and `Par` reject non-pairs. Failure stops the run at the first rejection.
    pub fn run<T>(&self, input: Value<T>) -> Option<Value<T>>
    where
        S: Primitive<T>,
    {
        match self {
            Self::Id => Some(input),
            Self::Step(step) => step.apply(input),
            Self::Seq(parts) => parts.1.run(parts.0.run(input)?),
            Self::Par(parts) => {
                let Value::Pair(mut pair) = input else {
                    return None;
                };
                *pair = (parts.0.run(pair.0)?, parts.1.run(pair.1)?);
                Some(Value::Pair(pair))
            }
            Self::Swap => {
                let Value::Pair(mut pair) = input else {
                    return None;
                };
                *pair = (pair.1, pair.0);
                Some(Value::Pair(pair))
            }
        }
    }
}
