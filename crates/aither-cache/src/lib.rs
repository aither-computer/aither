//! Call a pure Rust function through a cache on disk. The first call runs the
//! function; later calls with the same step ID and input read the result, in
//! this process or in another one.
//!
//! ```
//! use aither_cache::Cache;
//!
//! fn mean(xs: Vec<f32>) -> f32 {
//!     xs.iter().sum::<f32>() / xs.len() as f32
//! }
//!
//! # let dir = tempfile::tempdir()?;
//! # let dir = dir.path();
//! let cache = Cache::open(dir, 1 << 30)?;
//! let answer = cache.call("mean 1", mean, vec![1.0, 2.0, 6.0]);
//! assert_eq!(answer, 3.0);
//! assert_eq!(cache.call("mean 1", mean, vec![1.0, 2.0, 6.0]), answer);
//! # Ok::<(), std::io::Error>(())
//! ```
//!
//! Steps compose as ordinary calls do, so the compiler rejects a step that
//! does not fit the one before it:
//!
//! ```compile_fail
//! # use aither_cache::Cache;
//! # let dir = tempfile::tempdir().unwrap();
//! # let cache = Cache::open(dir.path(), 1 << 20).unwrap();
//! fn count(text: String) -> u32 { text.len() as u32 }
//! fn half(x: f32) -> f32 { x / 2.0 }
//!
//! let n = cache.call("count 1", count, "four".to_string());
//! cache.call("half 1", half, n); // expected `f32`, found `u32`
//! ```
//!
//! The same program with a matching type compiles:
//!
//! ```
//! # use aither_cache::Cache;
//! # let dir = tempfile::tempdir().unwrap();
//! # let cache = Cache::open(dir.path(), 1 << 20).unwrap();
//! fn count(text: String) -> u32 { text.len() as u32 }
//! fn half(x: u32) -> f32 { x as f32 / 2.0 }
//!
//! let n = cache.call("count 1", count, "four".to_string());
//! assert_eq!(cache.call("half 1", half, n), 2.0);
//! ```
//!
//! A step is a plain `fn`, so it cannot capture a variable that the key would
//! miss. Pass every parameter in the input:
//!
//! ```compile_fail
//! # use aither_cache::Cache;
//! # let dir = tempfile::tempdir().unwrap();
//! # let cache = Cache::open(dir.path(), 1 << 20).unwrap();
//! let rate = 0.1;
//! cache.call("scale 1", |x: f32| x * rate, 2.0); // expected fn pointer
//! ```
//!
//! ```
//! # use aither_cache::Cache;
//! # let dir = tempfile::tempdir().unwrap();
//! # let cache = Cache::open(dir.path(), 1 << 20).unwrap();
//! let rate = 0.1;
//! cache.call("scale 1", |(x, rate): (f32, f32)| x * rate, (2.0, rate));
//! ```
//!
//! # What you promise
//!
//! - The function is pure: its output depends on its input alone, not on a
//!   file, the clock, a random source or a global.
//! - The step ID changes whenever the function, anything it calls, or a type
//!   in its signature changes. The cache cannot see the code. The usual ID is
//!   a name and a version, such as `"mean 1"`.
//! - Input and output keep their meaning through serde. The function always
//!   sees the input as serde restores it, and the caller the output.
//! - Everyone who can write to the directory is trusted. The checksum of an
//!   entry finds damage, not a deliberate forgery.
//!
//! # Why the ID and not a hash of the code
//!
//! The key should cover the code of a step and its input. The input is in the
//! key. For the code you give an ID, which stands in for its hash, because
//! Rust offers a running program no hash that covers a function and all that
//! it calls. A hash of the source text misses the functions and crates that
//! the step uses. Machine code differs between compilers and builds, and
//! reading it needs `unsafe`. A hash of the whole program would forget every
//! result at each build, and two programs could not share one.
//!
//! The price is that the cache cannot notice a forgotten change of ID: it then
//! returns the result of the old code.
//!
//! # What is proved
//!
//! Lean proves the rest for the lookup itself: see [`aither_wire::run`], which
//! this crate calls, and `proofs/WireLaws.lean`. The files, serde and SHA-256
//! are tested, not proved.

use std::cell::Cell;
use std::convert::Infallible;
use std::fmt::Write as _;
use std::fs::{self, DirBuilder, File};
use std::io::{self, Read, Write};
use std::path::{Path, PathBuf};
use std::time::{Duration, SystemTime};

use aither_pipe::{Op, Pipe, Primitive, Value};
use aither_wire::{Code, Entry, MAX_BYTES, Store};
use serde::Serialize;
use serde::de::DeserializeOwned;
use sha2::{Digest, Sha256};
use tempfile::NamedTempFile;

const SUM: usize = 32;
const STAGE: &str = ".stage-";
/// A stage file this old belongs to a writer that crashed.
const STALE: Duration = Duration::from_secs(60 * 60);

/// A directory of results that threads and processes can share.
///
/// Each entry is one file, named by the SHA-256 of the step ID and the input.
/// It also holds that ID and input in full, and they are compared on every
/// hit, so a hash collision costs a call and never returns a wrong result. A
/// damaged entry counts as absent and the next call replaces it.
///
/// A cache that cannot be read or written only costs time: calls still
/// return the right answer.
///
/// It implements [`Store`], so [`aither_wire::run`] can run a whole
/// [`Pipe`] on it.
#[derive(Debug, Clone)]
pub struct Cache {
    dir: PathBuf,
    limit: u64,
}

impl Cache {
    /// Open the cache in `dir`, creating the directory if needed. After each
    /// new entry the ones unused for longest are deleted until all of them
    /// together take at most `limit` bytes. An entry larger than that, or
    /// than 1 GiB, is not kept.
    pub fn open(dir: impl Into<PathBuf>, limit: u64) -> io::Result<Self> {
        let dir = dir.into();
        let mut builder = DirBuilder::new();
        builder.recursive(true);
        #[cfg(unix)]
        std::os::unix::fs::DirBuilderExt::mode(&mut builder, 0o700);
        builder.create(&dir)?;
        Ok(Self { dir, limit })
    }

    /// Return `step(input)`, from the cache if this step ID has seen this
    /// input. See the [promises](crate#what-you-promise) this relies on.
    pub fn call<I, O>(&self, id: &str, step: fn(I) -> O, input: I) -> O
    where
        I: Serialize + DeserializeOwned,
        O: Serialize + DeserializeOwned,
    {
        let Ok(output) = self.cached(id, |input| Ok::<_, Infallible>(step(input)), input);
        output
    }

    /// Like [`call`](Self::call), for a step that can fail. An error is
    /// returned as it is and never kept, so the next call tries again.
    pub fn try_call<I, O, E>(&self, id: &str, step: fn(I) -> Result<O, E>, input: I) -> Result<O, E>
    where
        I: Serialize + DeserializeOwned,
        O: Serialize + DeserializeOwned,
    {
        self.cached(id, step, input)
    }

    fn cached<I, O, E>(&self, id: &str, step: impl Fn(I) -> Result<O, E>, input: I) -> Result<O, E>
    where
        I: Serialize + DeserializeOwned,
        O: Serialize + DeserializeOwned,
    {
        // Two steps that share an ID by mistake must not share results of
        // different types.
        let id = (id, std::any::type_name::<fn(I) -> O>());
        let (Ok(id), Ok(bytes)) = (postcard::to_stdvec(&id), postcard::to_stdvec(&input)) else {
            return step(input);
        };
        let unsaved = Cell::new(None);
        let pipe = Pipe::Step(Op::Apply(Step {
            id,
            step: &step,
            unsaved: &unsaved,
        }));
        let output = aither_wire::run(self, &pipe, Value::Leaf(bytes));
        if let Some(Value::Leaf(bytes)) = output
            && let Some(output) = read(&bytes)
        {
            return Ok(output);
        }
        // The step failed, or a type does not survive serde.
        unsaved.take().unwrap_or_else(|| step(input))
    }

    /// Read back what the cache holds, one entry at a time and in no
    /// particular order. Damaged entries are left out.
    pub fn entries(&self) -> io::Result<impl Iterator<Item = Entry>> {
        let files = self.files()?;
        Ok(files.into_iter().filter_map(|file| {
            let (_, bytes) = self.read(&file.path)?;
            aither_wire::decode(&bytes)
        }))
    }

    /// Delete every entry. Other files in the directory stay.
    pub fn clear(&self) -> io::Result<()> {
        self.files()?.iter().try_for_each(|file| remove(&file.path))
    }

    fn path(&self, key: &[u8]) -> PathBuf {
        let mut name = String::with_capacity(2 * SUM);
        for byte in Sha256::digest(key) {
            write!(name, "{byte:02x}").expect("a string takes any text");
        }
        self.dir.join(name)
    }

    fn read(&self, path: &Path) -> Option<(File, Vec<u8>)> {
        let mut options = File::options();
        options.read(true);
        #[cfg(unix)]
        {
            use rustix::fs::OFlags;
            use std::os::unix::fs::OpenOptionsExt;
            // A link or FIFO put in place of an entry must not be followed
            // or stall the run.
            options.custom_flags((OFlags::NOFOLLOW | OFlags::NONBLOCK).bits() as i32);
        }
        let mut file = options.open(path).ok()?;
        let meta = file.metadata().ok()?;
        let limit = self.limit.min((SUM + MAX_BYTES) as u64);
        if !meta.is_file() || meta.len() > limit {
            return None;
        }
        let len = meta.len().checked_sub(SUM as u64)?;
        let mut sum = [0; SUM];
        file.read_exact(&mut sum).ok()?;
        let mut entry = Vec::new();
        entry.try_reserve_exact(len as usize + 1).ok()?;
        // A file that grows after the check above fails its checksum.
        (&file).take(len + 1).read_to_end(&mut entry).ok()?;
        (sum == *Sha256::digest(&entry)).then_some((file, entry))
    }

    fn write(&self, key: &[u8], entry: &[u8]) -> io::Result<()> {
        if (SUM + entry.len()) as u64 > self.limit {
            return Ok(());
        }
        let mut stage = NamedTempFile::with_prefix_in(STAGE, &self.dir)?;
        stage.write_all(&Sha256::digest(entry))?;
        stage.write_all(entry)?;
        // The rename shows readers all of the entry or none of it. There is
        // no fsync: an entry torn by a power cut fails its checksum.
        stage.persist(self.path(key))?;
        self.shrink()
    }

    // Count what is on disk now, because other processes write here too.
    fn shrink(&self) -> io::Result<()> {
        let mut files = self.files()?;
        let mut size: u64 = files.iter().map(|file| file.len).sum();
        if size > self.limit {
            files.sort_unstable_by_key(|file| file.used);
            for file in files {
                remove(&file.path)?;
                size -= file.len;
                if size <= self.limit {
                    break;
                }
            }
        }
        Ok(())
    }

    // List the entries, and delete stage files that nobody will finish.
    fn files(&self) -> io::Result<Vec<CacheFile>> {
        let mut files = Vec::new();
        for item in fs::read_dir(&self.dir)? {
            let item = item?;
            let name = item.file_name();
            let Some(name) = name.to_str() else { continue };
            let staged = name.starts_with(STAGE);
            if !staged && (name.len() != 2 * SUM || !name.bytes().all(|c| c.is_ascii_hexdigit())) {
                continue;
            }
            let meta = match item.metadata() {
                Err(err) if err.kind() == io::ErrorKind::NotFound => continue,
                meta => meta?,
            };
            let used = meta.modified()?;
            if !staged {
                files.push(CacheFile {
                    path: item.path(),
                    len: meta.len(),
                    used,
                });
            } else if used.elapsed().is_ok_and(|age| age > STALE) {
                remove(&item.path())?;
            }
        }
        Ok(files)
    }
}

impl Store for Cache {
    fn load(&self, key: &[u8]) -> Option<Vec<u8>> {
        let (file, entry) = self.read(&self.path(key))?;
        // Eviction goes by this time. Without it the entry is only evicted
        // sooner.
        let _ = file.set_modified(SystemTime::now());
        Some(entry)
    }

    fn save(&self, key: &[u8], entry: &[u8]) {
        // The result is already computed. Failing to keep it is not an error
        // of the run.
        let _ = self.write(key, entry);
    }
}

struct CacheFile {
    path: PathBuf,
    len: u64,
    used: SystemTime,
}

fn remove(path: &Path) -> io::Result<()> {
    match fs::remove_file(path) {
        // Another process was faster.
        Err(err) if err.kind() == io::ErrorKind::NotFound => Ok(()),
        result => result,
    }
}

fn read<T: DeserializeOwned>(bytes: &[u8]) -> Option<T> {
    let (value, rest) = postcard::take_from_bytes(bytes).ok()?;
    rest.is_empty().then_some(value)
}

struct Step<'a, I, O, E> {
    id: Vec<u8>,
    step: &'a dyn Fn(I) -> Result<O, E>,
    // An outcome that has no entry: an error, or an output serde refuses.
    unsaved: &'a Cell<Option<Result<O, E>>>,
}

impl<I, O, E> Code for Step<'_, I, O, E> {
    fn id(&self) -> &[u8] {
        &self.id
    }
}

impl<I, O, E> Primitive<Vec<u8>> for Step<'_, I, O, E>
where
    I: DeserializeOwned,
    O: Serialize,
{
    fn apply(&self, input: Value<Vec<u8>>) -> Option<Value<Vec<u8>>> {
        let Value::Leaf(bytes) = input else {
            return None;
        };
        let outcome = (self.step)(read(&bytes)?);
        if let Ok(output) = &outcome
            && let Ok(bytes) = postcard::to_stdvec(output)
        {
            return Some(Value::Leaf(bytes));
        }
        self.unsaved.set(Some(outcome));
        None
    }
}
