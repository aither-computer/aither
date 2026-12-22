//! Named models beside the runs. A name has versions 1, 2, 3 and so on. A
//! version points at one run for good, and has a stage that can change.
//!
//! Each name is a directory `registry.d/NAME` with one small JSON file for
//! each change, numbered from `000001.json`. A file never changes after it is
//! published, and two writers can never publish the same number: the second
//! one reads the first one's change and decides again. So a change happens
//! completely or not at all, and the files are also the history.

use std::fmt;
use std::fs;
use std::io;
use std::path::{Path, PathBuf};
use std::str::FromStr;
use std::time::{SystemTime, UNIX_EPOCH};

use serde::{Deserialize, Serialize};

use super::{Error, Run, random_suffix, sha256, storage};

const DIR: &str = "registry.d";
const NAME_LIMIT: usize = 64;
const EVENT_LIMIT: usize = 16 << 10;
const MAX_EVENTS: usize = 10_000;
const MAX_MODELS: usize = 10_000;

/// What a version is used for. `staging` and `production` belong to at most
/// one version of a model at a time.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Stage {
    /// Registered and not used yet.
    None,
    /// Being tried out.
    Staging,
    /// The version that the bare name of the model means.
    Production,
    /// No longer used. It can be promoted again.
    Archived,
}

impl fmt::Display for Stage {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(match self {
            Self::None => "none",
            Self::Staging => "staging",
            Self::Production => "production",
            Self::Archived => "archived",
        })
    }
}

impl FromStr for Stage {
    type Err = Error;
    fn from_str(text: &str) -> Result<Self, Error> {
        [Self::None, Self::Staging, Self::Production, Self::Archived]
            .into_iter()
            .find(|stage| stage.to_string() == text)
            .ok_or(Error::Registry(
                "a stage is none, staging, production or archived".into(),
            ))
    }
}

/// Where a version comes from. A field that ends
/// in `sha256` is what `sha256sum` prints for that file.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Lineage {
    /// ID of the run.
    pub run: String,
    /// SHA-256 of the run's `run.json`.
    pub run_sha256: String,
    /// SHA-256 of the run's `model.safetensors`.
    pub model_sha256: String,
    /// SHA-256 of the training data, if the run recorded it.
    pub data_sha256: Option<String>,
    /// Version of aither that trained the model, if the run recorded it.
    pub aither: Option<String>,
    /// BLAKE3 digest of the program that trained the model, if the run recorded it.
    pub executable_blake3: Option<String>,
}

/// One version of a model.
#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct Version {
    /// The number of the version, from 1.
    pub version: u32,
    /// Its stage now.
    pub stage: Stage,
    /// Unix time in seconds when it was registered.
    pub registered: u64,
    /// The run, data and code behind it. These never change.
    #[serde(flatten)]
    pub lineage: Lineage,
}

/// One change to a model.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(tag = "event", rename_all = "lowercase")]
pub enum Event {
    /// A run became the next version.
    Register {
        /// Unix time in seconds.
        at: u64,
        /// The new version.
        version: u32,
        /// What it points at.
        #[serde(flatten)]
        lineage: Lineage,
    },
    /// A version moved to another stage.
    Promote {
        /// Unix time in seconds.
        at: u64,
        /// The version that moved.
        version: u32,
        /// Its stage before.
        from: Stage,
        /// Its stage after.
        to: Stage,
        /// The version that had the stage before, which the same change archived.
        archived: Option<u32>,
    },
}

/// A registered model with everything that happened to it.
#[derive(Debug, PartialEq, Serialize)]
pub struct Entry {
    /// Name of the model.
    pub name: String,
    /// All versions, in order.
    pub versions: Vec<Version>,
    /// All changes, in order.
    pub history: Vec<Event>,
}

impl Entry {
    /// The version in `staging` or `production`, if there is one.
    pub fn at(&self, stage: Stage) -> Option<&Version> {
        self.versions.iter().find(|v| v.stage == stage)
    }

    fn version(&self, version: u32) -> Result<&Version, Error> {
        (version as usize)
            .checked_sub(1)
            .and_then(|i| self.versions.get(i))
            .ok_or_else(|| Error::Registry(format!("{} has no version {version}", self.name)))
    }

    /// The change that moves `version` to a stage, given the state now.
    fn promotion(&self, at: u64, version: u32, to: Stage) -> Result<Event, Error> {
        let from = self.version(version)?.stage;
        if from == to {
            return Err(Error::Registry(format!(
                "{} version {version} is already in stage {to}",
                self.name
            )));
        }
        let exclusive = matches!(to, Stage::Staging | Stage::Production);
        Ok(Event::Promote {
            at,
            version,
            from,
            to,
            archived: self.at(to).filter(|_| exclusive).map(|v| v.version),
        })
    }

    /// Add a change, or refuse one that does not follow from the state.
    fn apply(&mut self, event: Event) -> Result<(), Error> {
        match &event {
            Event::Register {
                at,
                version,
                lineage,
            } => {
                if *version as usize != self.versions.len() + 1 {
                    return Err(Error::Registry("versions must count up from 1".into()));
                }
                self.versions.push(Version {
                    version: *version,
                    stage: Stage::None,
                    registered: *at,
                    lineage: lineage.clone(),
                });
            }
            Event::Promote {
                at,
                version,
                to,
                archived,
                ..
            } => {
                if event != self.promotion(*at, *version, *to)? {
                    return Err(Error::Registry(
                        "a stage does not follow the history".into(),
                    ));
                }
                if let Some(old) = archived {
                    self.versions[*old as usize - 1].stage = Stage::Archived;
                }
                self.versions[*version as usize - 1].stage = *to;
            }
        }
        self.history.push(event);
        Ok(())
    }
}

/// The models of one runs directory. Any number of processes can use it at
/// the same time.
///
/// ```
/// use aither_track::{Recipe, Registry, Stage};
/// # let dir = tempfile::tempdir()?;
/// # let runs = dir.path();
/// # let csv = b"x,target\n0,low\n1,low\n8,high\n9,high\n";
/// let run = Recipe { test: 1, ..Recipe::default() }.train("tiny", csv)?;
/// run.save(runs)?;
///
/// let models = Registry::new(runs);
/// let version = models.register("sizes", &run.id)?;
/// models.promote("sizes", version.version, Stage::Production)?;
/// let (version, run) = models.load("sizes")?;
/// assert_eq!((version.version, run.model.classes()), (1, 2));
/// # Ok::<(), Box<dyn std::error::Error>>(())
/// ```
#[derive(Debug, Clone)]
pub struct Registry {
    runs: PathBuf,
}

impl Registry {
    /// Use the registry beside the runs in this directory. The first
    /// registration creates its files.
    pub fn new(runs: impl Into<PathBuf>) -> Self {
        Self { runs: runs.into() }
    }

    /// Make a saved run the next version of a model, in stage `none`. The
    /// first one creates the model. A run can be registered more than once.
    pub fn register(&self, name: &str, run: &str) -> Result<Version, Error> {
        check_name(name)?;
        let (run, json, model) = Run::read(&self.runs, Some(run))?;
        let param = |key| run.params.get(key).cloned();
        let lineage = Lineage {
            run_sha256: sha256(&json),
            model_sha256: sha256(&model),
            data_sha256: param("data_sha256"),
            aither: param("aither"),
            executable_blake3: param("executable_blake3"),
            run: run.id,
        };
        let models = self.runs.join(DIR);
        fs::create_dir_all(models.join(name))?;
        storage::sync(&self.runs)?;
        storage::sync(&models)?;
        let entry = self.change(name, |entry, at| {
            Ok(Event::Register {
                at,
                version: entry.versions.len() as u32 + 1,
                lineage: lineage.clone(),
            })
        })?;
        Ok(entry.versions.into_iter().next_back().unwrap())
    }

    /// Move a version to another stage. If another version has `staging` or
    /// `production`, the same change archives that one, so a reader never
    /// sees two or none. The answer is the [`Event::Promote`] in the history.
    pub fn promote(&self, name: &str, version: u32, to: Stage) -> Result<Event, Error> {
        self.get(name)?;
        let entry = self.change(name, |entry, at| entry.promotion(at, version, to))?;
        Ok(entry.history.into_iter().next_back().unwrap())
    }

    /// Everything about one model.
    pub fn get(&self, name: &str) -> Result<Entry, Error> {
        let entry = self.read(name)?;
        if entry.history.is_empty() {
            return Err(no_model(name));
        }
        Ok(entry)
    }

    /// The names of all models, in alphabetical order.
    pub fn names(&self) -> Result<Vec<String>, Error> {
        let mut names = Vec::new();
        let models = self.runs.join(DIR);
        for name in list(&models, MAX_MODELS)? {
            // A crash before the first change leaves an empty directory.
            if check_name(&name).is_ok() && models.join(&name).join(file_name(1)).exists() {
                names.push(name);
            }
        }
        names.sort_unstable();
        Ok(names)
    }

    /// Load the run behind `NAME` (the version in production), `NAME@VERSION`,
    /// `NAME@staging` or `NAME@production`. Fails if the files of the run are
    /// not the ones that were registered.
    pub fn load(&self, model: &str) -> Result<(Version, Run), Error> {
        let (name, which) = model.split_once('@').unwrap_or((model, "production"));
        let entry = self.get(name)?;
        let version = match which.parse::<u32>() {
            // Only the plain spelling, so that a version has one address.
            Ok(number) if number.to_string() == which => entry.version(number)?,
            _ => match which.parse::<Stage>() {
                Ok(stage @ (Stage::Staging | Stage::Production)) => {
                    entry.at(stage).ok_or_else(|| {
                        Error::Registry(format!(
                            "{name} has no version in {stage}; use {name}@VERSION"
                        ))
                    })?
                }
                _ => {
                    return Err(Error::Registry(
                        "expected NAME, NAME@VERSION, NAME@staging or NAME@production".into(),
                    ));
                }
            },
        };
        let lineage = &version.lineage;
        let (run, json, model) = Run::read(&self.runs, Some(&lineage.run))?;
        if sha256(&json) != lineage.run_sha256 || sha256(&model) != lineage.model_sha256 {
            return Err(Error::Registry(format!(
                "the files of run {} changed after it became {name} version {}",
                run.id, version.version
            )));
        }
        Ok((version.clone(), run))
    }

    /// Publish the change that `decide` makes of the newest state. When
    /// another writer gets the number first, read its change and decide again.
    fn change(
        &self,
        name: &str,
        decide: impl Fn(&Entry, u64) -> Result<Event, Error>,
    ) -> Result<Entry, Error> {
        loop {
            let mut entry = self.read(name)?;
            let number = entry.history.len() + 1;
            if number > MAX_EVENTS {
                return Err(Error::Registry(format!(
                    "{name} has reached {MAX_EVENTS} changes; register under a new name"
                )));
            }
            let at = SystemTime::now().duration_since(UNIX_EPOCH)?.as_secs();
            let event = decide(&entry, at)?;
            let json = serde_json::to_vec(&event)?;
            entry.apply(event)?;
            if publish(&self.runs.join(DIR).join(name), number, &json)? {
                return Ok(entry);
            }
        }
    }

    /// Replay the changes of a model. A model without a directory has none.
    fn read(&self, name: &str) -> Result<Entry, Error> {
        check_name(name)?;
        let mut entry = Entry {
            name: name.into(),
            versions: Vec::new(),
            history: Vec::new(),
        };
        let path = self.runs.join(DIR);
        // Leftover staging files of a crash share the directory.
        let last = list(&path.join(name), 2 * MAX_EVENTS)?
            .iter()
            .filter_map(|file| file.strip_suffix(".json")?.parse::<usize>().ok())
            .max();
        let Some(last) = last else {
            return Ok(entry);
        };
        let files = storage::Directory::open(&path)?.run(name)?;
        // Writers may add files meanwhile, but every number up to `last` was
        // published before it. One that is missing was deleted.
        for number in 1..=last.min(MAX_EVENTS) {
            let damaged = |err: &dyn fmt::Display| {
                Error::Registry(format!("{name}/{}: {err}", file_name(number)))
            };
            let json = files
                .read(&file_name(number), EVENT_LIMIT)
                .map_err(|err| damaged(&err))?;
            let event = serde_json::from_slice(&json).map_err(|err| damaged(&err))?;
            entry.apply(event).map_err(|err| damaged(&err))?;
        }
        Ok(entry)
    }
}

fn no_model(name: &str) -> Error {
    Error::Registry(format!("no model is named {name}"))
}

// Lowercase only: some file systems ignore case. The names are also safe in
// a URL path and in a metric label.
fn check_name(name: &str) -> Result<(), Error> {
    if name.is_empty()
        || name.len() > NAME_LIMIT
        || name.starts_with(['-', '_'])
        || !name
            .bytes()
            .all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || matches!(c, b'-' | b'_'))
    {
        return Err(Error::Registry(format!(
            "a model name has 1 to {NAME_LIMIT} lowercase letters, digits, - and _, and starts \
             with a letter or digit"
        )));
    }
    Ok(())
}

fn file_name(number: usize) -> String {
    format!("{number:06}.json")
}

/// The UTF-8 names in a directory, or none if there is no directory.
fn list(dir: &Path, limit: usize) -> Result<Vec<String>, Error> {
    let entries = match fs::read_dir(dir) {
        Err(err) if err.kind() == io::ErrorKind::NotFound => return Ok(Vec::new()),
        entries => entries?,
    };
    let mut names = Vec::new();
    for (count, entry) in entries.enumerate() {
        if count == limit {
            return Err(Error::Registry(format!(
                "{} has more than {limit} files",
                dir.display()
            )));
        }
        names.extend(entry?.file_name().into_string().ok());
    }
    Ok(names)
}

/// Write a complete, synced file and give it its number in one step. Returns
/// false if the number is taken.
fn publish(dir: &Path, number: usize, json: &[u8]) -> Result<bool, Error> {
    let prefix = format!(".stage-{:032x}", random_suffix()?);
    let mut builder = tempfile::Builder::new();
    builder.prefix(&prefix).rand_bytes(0);
    // Like the files of a run: readable as far as the umask allows.
    #[cfg(unix)]
    builder.permissions(std::os::unix::fs::PermissionsExt::from_mode(0o666));
    let mut file = builder.tempfile_in(dir)?;
    io::Write::write_all(&mut file, json)?;
    file.as_file().sync_all()?;
    match file.persist_noclobber(dir.join(file_name(number))) {
        Ok(_) => {}
        Err(err) if err.error.kind() == io::ErrorKind::AlreadyExists => return Ok(false),
        Err(err) => return Err(err.error.into()),
    }
    storage::sync(dir)?;
    Ok(true)
}

#[cfg(test)]
mod tests;
