//! Immutable runs in a local directory. Each ID names a directory with
//! `run.json` (parameters, metric series and labels) and `model.safetensors`
//! (F32 `weights` and `biases`). `latest` contains the last published ID.
//! A [`Recipe`] trains a run, [`Run::verify`] repeats it, and a [`Registry`]
//! gives runs names, versions and stages.

use std::borrow::Cow;
use std::collections::BTreeMap;
use std::fs::{self, File};
use std::io::{self, Write};
use std::path::Path;
use std::time::{SystemTime, UNIX_EPOCH};

use aither_learn::Model;
use safetensors::tensor::{Dtype, SafeTensors, TensorView};
use serde::{Deserialize, Serialize};

mod recipe;
mod registry;
mod storage;
#[cfg(test)]
mod tests;

pub use recipe::{Outcome, Recipe, Report, Tolerance, sha256};
pub use registry::{Entry, Event, Lineage, Registry, Stage, Version};
use storage::Directory;

const ID_LIMIT: usize = 64;
const JSON_LIMIT: usize = 8 << 20;
const MODEL_LIMIT: usize = 64 << 20;
const JSON: &str = "run.json";
const MODEL: &str = "model.safetensors";

/// An experiment could not be created, saved or restored.
#[derive(Debug, thiserror::Error)]
pub enum Error {
    /// The system clock is before the Unix epoch.
    #[error(transparent)]
    Clock(#[from] std::time::SystemTimeError),
    /// No ID or staging path is generated without system randomness.
    #[error("cannot obtain run randomness: {0}")]
    Random(#[from] getrandom::Error),
    /// An operation in the runs directory failed.
    #[error("run storage: {0}")]
    Io(#[from] io::Error),
    /// The metadata does not follow the run schema.
    #[error("invalid run.json: {0}")]
    Json(#[from] serde_json::Error),
    /// The model file could not be encoded or decoded.
    #[error("model.safetensors: {0}")]
    Tensor(#[from] safetensors::SafeTensorError),
    /// The tensors do not form a valid model.
    #[error(transparent)]
    Model(#[from] aither_learn::Error),
    /// The record is inconsistent or exceeds a storage limit.
    #[error("invalid run: {0}")]
    Invalid(&'static str),
    /// A registry request or file is not valid.
    #[error("registry: {0}")]
    Registry(String),
    /// The training data is not a usable CSV.
    #[error(transparent)]
    Data(#[from] aither_data::Error),
    /// Both sides of the split need a row.
    #[error("the test rows must leave at least one training row and one test row")]
    Split,
    /// The run cannot be repeated from its record.
    #[error(
        "the run has no usable {0:?} parameter, so it cannot be repeated: an older aither made it, or a program without Recipe::train"
    )]
    NotRecorded(&'static str),
    /// The bytes of the CSV are not those the run was trained on.
    #[error("the data changed: the run records SHA-256 {recorded}, this file has {actual}")]
    DataChanged {
        /// Digest in the run.
        recorded: String,
        /// Digest of the given bytes.
        actual: String,
    },
    /// The run used an algorithm that this version does not have.
    #[error("this aither cannot repeat a run with {key} {value:?}")]
    Unsupported {
        /// Name of the parameter.
        key: &'static str,
        /// Its recorded value.
        value: String,
    },
}

/// A training experiment and its classifier.
#[derive(Debug, PartialEq, Serialize)]
pub struct Run {
    /// Directory name, generated from the start time and 128 random bits.
    pub id: String,
    /// Human-readable experiment name.
    pub name: String,
    /// Unix time in seconds.
    pub started: u64,
    /// Named training settings.
    pub params: BTreeMap<String, String>,
    /// Finite measurements in step order for each metric.
    pub metrics: BTreeMap<String, Vec<f32>>,
    /// Names in model output order, or empty for numbered classes.
    pub classes: Vec<String>,
    /// The trained classifier, stored separately from the JSON metadata.
    #[serde(skip)]
    pub model: Model,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Metadata {
    id: String,
    name: String,
    started: u64,
    params: BTreeMap<String, String>,
    metrics: BTreeMap<String, Vec<f32>>,
    classes: Vec<String>,
}

fn random_suffix() -> Result<u128, Error> {
    let mut bytes = [0; 16];
    getrandom::fill(&mut bytes)?;
    Ok(u128::from_le_bytes(bytes))
}

fn check_id(id: &str) -> Result<(), Error> {
    if id.is_empty()
        || id.len() > ID_LIMIT
        || id.eq_ignore_ascii_case("latest")
        || !id
            .bytes()
            .all(|c| c.is_ascii_alphanumeric() || matches!(c, b'-' | b'_'))
    {
        return Err(Error::Invalid("invalid run ID"));
    }
    Ok(())
}

impl Run {
    /// Start an unrecorded experiment with empty parameters, metrics and labels.
    pub fn new(name: String, model: Model) -> Result<Self, Error> {
        let started = SystemTime::now().duration_since(UNIX_EPOCH)?.as_secs();
        Ok(Self {
            id: format!("{started}-{:032x}", random_suffix()?),
            name,
            started,
            params: BTreeMap::new(),
            metrics: BTreeMap::new(),
            classes: Vec::new(),
            model,
        })
    }

    fn validate(&self) -> Result<(), Error> {
        if !self.classes.is_empty() && self.classes.len() != self.model.classes() {
            return Err(Error::Invalid("expected one label per model class"));
        }
        if self.metrics.values().flatten().any(|v| !v.is_finite()) {
            return Err(Error::Invalid("non-finite metric"));
        }
        Ok(())
    }

    /// Publish once, without replacing an existing run. The limits are 8 MiB
    /// for the JSON and 64 MiB for the model. Readers see a complete run even
    /// when writers race. If updating `latest` fails, the ID remains readable.
    pub fn save(&self, dir: impl AsRef<Path>) -> Result<(), Error> {
        let dir = dir.as_ref();
        check_id(&self.id)?;
        self.validate()?;
        let prefix = format!(".stage-{:032x}", random_suffix()?);
        fs::create_dir_all(dir)?;
        // The entire staging name comes from getrandom, not a fallback PRNG.
        let stage = tempfile::Builder::new()
            .prefix(&prefix)
            .rand_bytes(0)
            .tempdir_in(dir)?;
        let run = stage.path().join("run");
        let latest = stage.path().join("latest");
        fs::create_dir(&run)?;
        let mut json = io::BufWriter::new(File::create_new(run.join(JSON))?);
        serde_json::to_writer(&mut json, self)?;
        json.flush()?;
        if json.get_ref().metadata()?.len() > JSON_LIMIT as u64 {
            return Err(Error::Invalid("run.json exceeds 8 MiB"));
        }
        json.get_ref().sync_all()?;
        drop(json);
        write_file(&run.join(MODEL), &encode(&self.model)?)?;
        write_file(&latest, self.id.as_bytes())?;
        storage::sync(&run)?;
        // Renaming a directory cannot replace an already populated directory.
        fs::rename(run, dir.join(&self.id))?;
        storage::sync(dir)?;
        fs::rename(latest, dir.join("latest"))?;
        storage::sync(dir)?;
        Ok(())
    }

    /// Restore an explicit ID, or the last published run for `None`.
    pub fn load(dir: impl AsRef<Path>, id: Option<&str>) -> Result<Self, Error> {
        Ok(Self::read(dir.as_ref(), id)?.0)
    }

    /// Restore a run, and return the bytes of its JSON and model files too.
    fn read(dir: &Path, id: Option<&str>) -> Result<(Self, Vec<u8>, Vec<u8>), Error> {
        let root = Directory::open(dir)?;
        let latest;
        let id = match id {
            Some(id) => id,
            None => {
                latest = root.read("latest", ID_LIMIT + 1)?;
                std::str::from_utf8(latest.strip_suffix(b"\n").unwrap_or(&latest))
                    .map_err(|_| Error::Invalid("invalid latest ID"))?
            }
        };
        check_id(id)?;
        let files = root.run(id)?;
        let json = files.read(JSON, JSON_LIMIT)?;
        let model = files.read(MODEL, MODEL_LIMIT)?;
        let meta: Metadata = serde_json::from_slice(&json)?;
        if meta.id != id {
            return Err(Error::Invalid("ID does not match directory"));
        }
        let run = Self {
            id: meta.id,
            name: meta.name,
            started: meta.started,
            params: meta.params,
            metrics: meta.metrics,
            classes: meta.classes,
            model: decode(&model)?,
        };
        run.validate()?;
        Ok((run, json, model))
    }
}

fn write_file(path: &Path, bytes: &[u8]) -> io::Result<()> {
    let mut file = File::create_new(path)?;
    file.write_all(bytes)?;
    file.sync_all()
}

fn little_endian(values: &[f32]) -> Cow<'_, [u8]> {
    #[cfg(target_endian = "little")]
    {
        Cow::Borrowed(bytemuck::cast_slice(values))
    }
    #[cfg(target_endian = "big")]
    {
        Cow::Owned(values.iter().flat_map(|v| v.to_le_bytes()).collect())
    }
}

fn encode(model: &Model) -> Result<Vec<u8>, Error> {
    if model.weights().len() + model.biases().len() > MODEL_LIMIT / size_of::<f32>() {
        return Err(Error::Invalid("model exceeds 64 MiB"));
    }
    let weights = little_endian(model.weights());
    let biases = little_endian(model.biases());
    let shape = vec![model.classes(), model.features()];
    let tensors = [
        ("weights", TensorView::new(Dtype::F32, shape, &weights)?),
        (
            "biases",
            TensorView::new(Dtype::F32, vec![model.classes()], &biases)?,
        ),
    ];
    let bytes = safetensors::serialize(tensors, None)?;
    if bytes.len() > MODEL_LIMIT {
        return Err(Error::Invalid("model exceeds 64 MiB"));
    }
    Ok(bytes)
}

fn decode(bytes: &[u8]) -> Result<Model, Error> {
    // Only two tensors: bound header allocations independently of their data.
    if let Some((size, _)) = bytes.split_first_chunk::<8>()
        && u64::from_le_bytes(*size) > 8192
    {
        return Err(Error::Invalid("oversized model header"));
    }
    let tensors = SafeTensors::deserialize(bytes)?;
    let weights = tensors.tensor("weights")?;
    let biases = tensors.tensor("biases")?;
    if tensors.len() != 2
        || weights.dtype() != Dtype::F32
        || biases.dtype() != Dtype::F32
        || weights.shape().len() != 2
        || biases.shape() != [weights.shape()[0]]
    {
        return Err(Error::Invalid(
            "expected F32 weights [classes, features] and biases [classes]",
        ));
    }
    let values = |tensor: TensorView<'_>| {
        tensor
            .data()
            .as_chunks::<4>()
            .0
            .iter()
            .copied()
            .map(f32::from_le_bytes)
            .collect()
    };
    Ok(Model::from_parts(values(weights), values(biases))?)
}
