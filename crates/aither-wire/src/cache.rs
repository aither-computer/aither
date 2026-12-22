use alloc::boxed::Box;
use alloc::vec::Vec;

use aither_pipe::{Op, Pipe, Primitive, Value};

use crate::{Code, HEADER, MAX_DEPTH, append, key, put_bytes, put_value, take_header, take_value};

/// Where entries live between runs. A store is free to forget entries and to
/// confuse keys: [`run`] compares the full key before it uses an entry. It
/// must not invent entries that [`run`] never saved.
pub trait Store {
    /// The entry last saved under this key, if it is still there.
    fn load(&self, key: &[u8]) -> Option<Vec<u8>>;

    /// Offer an entry. It starts with the bytes of its key.
    fn save(&self, key: &[u8], entry: &[u8]);
}

// The bytes of `key` for a pipeline with this one step.
fn step_key<S: Code>(step: &S, input: &Value<Vec<u8>>) -> Option<Vec<u8>> {
    let out = append(append(Vec::new(), HEADER)?, &[1])?;
    put_value(input, put_bytes(out, step.id())?, MAX_DEPTH)
}

pub(crate) fn lookup<C: Store>(store: &C, key: &[u8]) -> Option<Value<Vec<u8>>> {
    let entry = store.load(key)?;
    let (output, rest) = take_value(take_header(&entry, key)?, MAX_DEPTH)?;
    if rest.is_empty() { Some(output) } else { None }
}

fn remember<C: Store>(store: &C, key: Vec<u8>, output: &Value<Vec<u8>>) {
    let len = key.len();
    if let Some(entry) = put_value(output, key, MAX_DEPTH) {
        let (key, _) = entry.split_at(len);
        store.save(key, &entry);
    }
}

struct Cached<'a, S, C> {
    step: &'a S,
    store: &'a C,
}

impl<S: Code + Primitive<Vec<u8>>, C: Store> Primitive<Vec<u8>> for Cached<'_, S, C> {
    fn apply(&self, input: Value<Vec<u8>>) -> Option<Value<Vec<u8>>> {
        let Some(key) = step_key(self.step, &input) else {
            return self.step.apply(input);
        };
        if let Some(output) = lookup(self.store, &key) {
            return Some(output);
        }
        let output = self.step.apply(input)?;
        remember(self.store, key, &output);
        Some(output)
    }
}

fn attach<'a, S, C>(store: &'a C, pipe: &'a Pipe<Op<S>>) -> Pipe<Op<Cached<'a, S, C>>> {
    match pipe {
        Pipe::Id => Pipe::Id,
        Pipe::Step(Op::Apply(step)) => Pipe::Step(Op::Apply(Cached { step, store })),
        Pipe::Step(Op::Associate) => Pipe::Step(Op::Associate),
        Pipe::Step(Op::Unassociate) => Pipe::Step(Op::Unassociate),
        Pipe::Step(Op::AddUnit) => Pipe::Step(Op::AddUnit),
        Pipe::Step(Op::DropUnit) => Pipe::Step(Op::DropUnit),
        Pipe::Seq(parts) => Pipe::Seq(Box::new((attach(store, &parts.0), attach(store, &parts.1)))),
        Pipe::Par(parts) => Pipe::Par(Box::new((attach(store, &parts.0), attach(store, &parts.1)))),
        Pipe::Swap => Pipe::Swap,
    }
}

/// Run a pipeline, taking what the store already knows and saving the rest.
/// Returns exactly what `pipe.run(input)` returns, provided the steps keep
/// the promise of [`Code`] and the store that of [`Store`].
///
/// Each application step has an entry, and so has a composed pipeline as a
/// whole: an unchanged pipeline needs one lookup, and after a change to one
/// step the steps before it are still found. Rejected inputs and values too
/// large or too deep for a record are computed again on every run.
///
/// This visits the whole pipeline before it runs, one stack frame for each
/// level of nesting. A pipeline tens of thousands of levels deep can exhaust
/// the stack here even where `pipe.run` would reject the input at once.
pub fn run<S, C>(store: &C, pipe: &Pipe<Op<S>>, input: Value<Vec<u8>>) -> Option<Value<Vec<u8>>>
where
    S: Code + Primitive<Vec<u8>>,
    C: Store,
{
    let whole = matches!(pipe, Pipe::Seq(_) | Pipe::Par(_));
    let key = if whole { key(pipe, &input) } else { None };
    let Some(key) = key else {
        return attach(store, pipe).run(input);
    };
    if let Some(output) = lookup(store, &key) {
        return Some(output);
    }
    let output = attach(store, pipe).run(input)?;
    remember(store, key, &output);
    Some(output)
}
