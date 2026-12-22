//! Cached calls equal plain calls on a real directory, whatever happens to it.

use std::cell::Cell;
use std::collections::BTreeMap;
use std::fs::{self, File};
use std::path::PathBuf;
use std::process::Command;
use std::time::{Duration, SystemTime};

use aither_cache::Cache;
use aither_pipe::{Op, Pipe, Primitive, Value};
use aither_wire::Code;
use proptest::prelude::*;
use serde::{Deserialize, Serialize};
use tempfile::{TempDir, tempdir};

thread_local!(static CALLS: Cell<usize> = const { Cell::new(0) });

fn count() {
    CALLS.set(CALLS.get() + 1);
}

/// How often `f` ran a step, and what it returned.
fn calls<T>(f: impl FnOnce() -> T) -> (usize, T) {
    let before = CALLS.get();
    let value = f();
    (CALLS.get() - before, value)
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
struct Table {
    names: Vec<String>,
    rows: BTreeMap<String, Vec<f32>>,
}

fn scale((table, factor): (Table, f32)) -> Table {
    count();
    let rows = table.rows.into_iter().map(|(name, row)| {
        let row = row.iter().map(|x| x * factor).collect();
        (name, row)
    });
    Table {
        names: table.names,
        rows: rows.collect(),
    }
}

fn sum(xs: Vec<u32>) -> u64 {
    count();
    xs.iter().map(|&x| u64::from(x)).sum()
}

fn sum_and_one(xs: Vec<u32>) -> u64 {
    sum(xs) + 1
}

fn parse(text: String) -> Result<i32, String> {
    count();
    text.parse().map_err(|_| format!("{text:?} is no number"))
}

fn open(limit: u64) -> (TempDir, Cache) {
    let dir = tempdir().unwrap();
    let cache = Cache::open(dir.path().join("cache"), limit).unwrap();
    (dir, cache)
}

fn files(dir: &TempDir) -> Vec<PathBuf> {
    let files = fs::read_dir(dir.path().join("cache")).unwrap();
    files.map(|file| file.unwrap().path()).collect()
}

fn table() -> impl Strategy<Value = Table> {
    let row = prop::collection::vec(any::<f32>(), 0..5);
    (
        prop::collection::vec(any::<String>(), 0..4),
        prop::collection::btree_map(any::<String>(), row, 0..4),
    )
        .prop_map(|(names, rows)| Table { names, rows })
}

fn bits(table: &Table) -> Vec<(&str, Vec<u32>)> {
    let rows = table.rows.iter();
    rows.map(|(name, row)| (name.as_str(), row.iter().map(|x| x.to_bits()).collect()))
        .collect()
}

/// A step for pipelines: appends its ID to a leaf.
#[derive(Clone, Debug)]
struct Append(Vec<u8>);

impl Code for Append {
    fn id(&self) -> &[u8] {
        &self.0
    }
}

impl Primitive<Vec<u8>> for Append {
    fn apply(&self, input: Value<Vec<u8>>) -> Option<Value<Vec<u8>>> {
        count();
        let Value::Leaf(mut bytes) = input else {
            return None;
        };
        bytes.extend(&self.0);
        Some(Value::Leaf(bytes))
    }
}

fn pipe() -> impl Strategy<Value = Pipe<Op<Append>>> {
    prop_oneof![
        4 => prop::collection::vec(any::<u8>(), 0..3).prop_map(|id| Pipe::Step(Op::Apply(Append(id)))),
        1 => Just(Pipe::Id),
        1 => Just(Pipe::Swap),
        1 => Just(Pipe::Step(Op::AddUnit)),
        1 => Just(Pipe::Step(Op::DropUnit)),
    ]
    .prop_recursive(3, 8, 2, |p| {
        (p.clone(), p, any::<bool>()).prop_map(|(a, b, par)| if par { a.par(b) } else { a.then(b) })
    })
}

fn value() -> impl Strategy<Value = Value<Vec<u8>>> {
    prop_oneof![
        Just(Value::Unit),
        prop::collection::vec(any::<u8>(), 0..4).prop_map(Value::Leaf)
    ]
    .prop_recursive(2, 6, 2, |v| {
        (v.clone(), v).prop_map(|(a, b)| Value::pair(a, b))
    })
}

proptest! {
    #![proptest_config(ProptestConfig::with_cases(48))]

    #[test]
    fn a_cached_call_equals_a_plain_call(table in table(), factor: f32) {
        let (_dir, cache) = open(1 << 20);
        let plain = scale((table.clone(), factor));
        for expected in [1, 0] {
            let input = (table.clone(), factor);
            let (n, answer) = calls(|| cache.call("scale 1", scale, input));
            prop_assert_eq!(n, expected);
            prop_assert_eq!(&answer.names, &plain.names);
            prop_assert_eq!(bits(&answer), bits(&plain));
        }
    }

    #[test]
    fn a_cached_pipeline_equals_a_plain_run(
        runs in prop::collection::vec((pipe(), value()), 1..4),
    ) {
        let (_dir, cache) = open(1 << 20);
        for (pipe, input) in runs.iter().chain(&runs) {
            let cached = aither_wire::run(&cache, pipe, input.clone());
            prop_assert_eq!(cached, pipe.run(input.clone()));
        }
    }

    #[test]
    fn another_input_or_id_misses(xs: Vec<u32>, ys: Vec<u32>, a in "[a-c]{0,2}", b in "[a-c]{0,2}") {
        let (_dir, cache) = open(1 << 20);
        cache.call(&a, sum, xs.clone());
        let (n, answer) = calls(|| cache.call(&a, sum, ys.clone()));
        prop_assert_eq!(n == 0, xs == ys);
        prop_assert_eq!(answer, sum(ys));
        let (n, answer) = calls(|| cache.call(&b, sum, xs.clone()));
        prop_assert_eq!(n == 0, a == b);
        prop_assert_eq!(answer, sum(xs));
    }

    /// Flip, cut or append: the call runs the step again and repairs the entry.
    #[test]
    fn a_damaged_entry_is_computed_again(
        xs in prop::collection::vec(any::<u32>(), 0..8), at: prop::sample::Index,
        flip in 1u8.., kind in 0..3,
    ) {
        let (dir, cache) = open(1 << 20);
        let answer = cache.call("sum 1", sum, xs.clone());
        let [file] = &files(&dir)[..] else { panic!("expected one entry") };
        let mut bytes = fs::read(file).unwrap();
        let at = at.index(bytes.len());
        match kind {
            0 => bytes[at] ^= flip,
            1 => bytes.truncate(at),
            _ => bytes.push(flip),
        }
        fs::write(file, bytes).unwrap();
        prop_assert_eq!(cache.entries().unwrap().count(), 0);
        for expected in [1, 0] {
            prop_assert_eq!(calls(|| cache.call("sum 1", sum, xs.clone())), (expected, answer));
        }
    }
}

#[test]
fn an_entry_under_the_wrong_name_is_a_miss() {
    // What a collision of SHA-256 would look like: a sound entry for another
    // input, found where this input's entry belongs.
    let (dir, cache) = open(1 << 20);
    cache.call("sum 1", sum, vec![1, 2]);
    let one = files(&dir);
    cache.call("sum 1", sum, vec![3, 4]);
    let other = files(&dir).into_iter().find(|f| !one.contains(f)).unwrap();
    fs::copy(&one[0], &other).unwrap();
    assert_eq!(calls(|| cache.call("sum 1", sum, vec![3, 4])), (1, 7));
    assert_eq!(calls(|| cache.call("sum 1", sum, vec![1, 2])), (0, 3));
}

#[test]
fn an_error_is_returned_and_not_kept() {
    let (dir, cache) = open(1 << 20);
    for _ in 0..2 {
        let (n, answer) = calls(|| cache.try_call("parse 1", parse, "x".to_string()));
        assert_eq!((n, answer), (1, Err("\"x\" is no number".to_string())));
    }
    assert!(files(&dir).is_empty());
    for expected in [1, 0] {
        let call = calls(|| cache.try_call("parse 1", parse, "12".to_string()));
        assert_eq!(call, (expected, Ok(12)));
    }
}

#[test]
fn a_reused_id_does_not_mix_types() {
    fn bits(x: f32) -> u32 {
        x.to_bits()
    }
    fn whole(x: f32) -> f32 {
        x.floor()
    }
    let (_dir, cache) = open(1 << 20);
    assert_eq!(cache.call("f", bits, 1.5), 1.5f32.to_bits());
    assert_eq!(cache.call("f", whole, 1.5), 1.0);
}

#[test]
fn a_type_that_does_not_survive_serde_still_gets_its_answer() {
    #[derive(Serialize, Deserialize, PartialEq, Debug)]
    #[serde(untagged)] // postcard writes this but cannot read it
    enum Odd {
        Number(u32),
    }
    fn odd(x: u32) -> Odd {
        Odd::Number(x)
    }
    let (_dir, cache) = open(1 << 20);
    for _ in 0..2 {
        assert_eq!(cache.call("odd 1", odd, 3), Odd::Number(3));
    }
}

#[test]
fn the_least_recently_used_entries_go_first() {
    fn blob(n: u8) -> Vec<u8> {
        count();
        vec![n; 1000]
    }
    let (dir, cache) = open(3500);
    let age = |file: &PathBuf, hours: u64| {
        let file = File::options().write(true).open(file).unwrap();
        file.set_modified(SystemTime::now() - Duration::from_secs(3600 * hours))
            .unwrap();
    };
    let mut known = Vec::new();
    for n in 0..3 {
        cache.call("blob 1", blob, n);
        let new = files(&dir).into_iter().find(|f| !known.contains(f));
        known.push(new.unwrap());
    }
    for (file, hours) in known.iter().zip([3, 2, 1]) {
        age(file, hours);
    }
    // Reading the oldest entry makes the second one the oldest.
    assert_eq!(calls(|| cache.call("blob 1", blob, 0)).0, 0);
    cache.call("blob 1", blob, 3);
    let held: u64 = files(&dir)
        .iter()
        .map(|f| f.metadata().unwrap().len())
        .sum();
    assert!(held <= 3500, "{held} bytes");
    for (n, expected) in [(0, 0), (2, 0), (3, 0), (1, 1)] {
        assert_eq!(calls(|| cache.call("blob 1", blob, n)).0, expected, "{n}");
    }
}

#[test]
fn an_entry_beyond_the_limit_is_not_kept() {
    let (dir, cache) = open(64);
    for _ in 0..2 {
        assert_eq!(calls(|| cache.call("sum 1", sum, vec![9; 100])), (1, 900));
    }
    assert!(files(&dir).is_empty());
}

#[test]
fn clear_deletes_entries_and_stale_stages_only() {
    let (dir, cache) = open(1 << 20);
    cache.call("sum 1", sum, vec![1]);
    cache.call("sum 1", sum, vec![2]);
    let at = |name: &str| dir.path().join("cache").join(name);
    for name in ["notes.txt", ".stage-new", ".stage-old"] {
        fs::write(at(name), name).unwrap();
    }
    let old = File::options().write(true).open(at(".stage-old")).unwrap();
    old.set_modified(SystemTime::now() - Duration::from_secs(7200))
        .unwrap();
    assert_eq!(cache.entries().unwrap().count(), 2);
    cache.clear().unwrap();
    let mut left = files(&dir);
    left.sort();
    assert_eq!(left, [at(".stage-new"), at("notes.txt")]);
    assert_eq!(calls(|| cache.call("sum 1", sum, vec![1])), (1, 1));
}

#[test]
fn a_directory_that_disappears_costs_only_time() {
    let (dir, cache) = open(1 << 20);
    fs::remove_dir_all(dir.path().join("cache")).unwrap();
    for _ in 0..2 {
        assert_eq!(calls(|| cache.call("sum 1", sum, vec![4, 5])), (1, 9));
    }
    assert!(cache.entries().is_err());
}

#[cfg(unix)]
#[test]
fn links_and_pipes_are_misses() {
    let (dir, cache) = open(1 << 20);
    cache.call("sum 1", sum, vec![6]);
    let [file] = &files(&dir)[..] else {
        panic!("expected one entry")
    };
    let real = dir.path().join("elsewhere");
    fs::rename(file, &real).unwrap();
    std::os::unix::fs::symlink(&real, file).unwrap();
    assert_eq!(calls(|| cache.call("sum 1", sum, vec![6])), (1, 6));
    fs::remove_file(file).unwrap();
    rustix::fs::mkfifoat(rustix::fs::CWD, file, rustix::fs::Mode::RWXU).unwrap();
    assert_eq!(calls(|| cache.call("sum 1", sum, vec![6])), (1, 6));
    // The new entry replaced the pipe.
    assert_eq!(calls(|| cache.call("sum 1", sum, vec![6])), (0, 6));
}

const SHARED: &str = "AITHER_CACHE_TEST_DIR";

/// The work of one process in the test below.
#[test]
fn worker() {
    let Some(dir) = std::env::var_os(SHARED) else {
        return;
    };
    // Small enough that processes evict each other's entries all the time.
    let cache = Cache::open(dir, 2000).unwrap();
    for round in 0..300u32 {
        let xs = vec![round % 23; 40];
        assert_eq!(cache.call("sum 1", sum, xs.clone()), sum(xs.clone()));
        assert_eq!(cache.call("sum 2", sum_and_one, xs.clone()), sum(xs) + 1);
        if round % 100 == 99 {
            cache.clear().unwrap();
        }
    }
}

#[test]
fn processes_share_a_directory() {
    let dir = tempdir().unwrap();
    let test = std::env::current_exe().unwrap();
    let workers: Vec<_> = (0..4)
        .map(|_| {
            Command::new(&test)
                .args(["--exact", "worker"])
                .env(SHARED, dir.path())
                .stdout(std::process::Stdio::null())
                .spawn()
                .unwrap()
        })
        .collect();
    for mut worker in workers {
        assert!(worker.wait().unwrap().success());
    }
    // No stage file is left behind, and every entry that is left is whole.
    let cache = Cache::open(dir.path(), 2000).unwrap();
    assert_eq!(
        cache.entries().unwrap().count(),
        fs::read_dir(dir.path()).unwrap().count()
    );
}
