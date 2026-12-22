//! Train from a CSV, record what is needed to do it again, and check that a
//! recorded run can be repeated. Everything is kept in [`Run::params`], which
//! is plain text in `run.json`, so older versions of aither still read it.

use std::fs::File;
use std::io::Read;
use std::sync::OnceLock;

use aither_data::Frame;
use aither_learn::{Config, Model, ORDER, SPLIT, split, tolerance};
use serde::Serialize;
use sha2::{Digest, Sha256};

use super::{Error, Run};

/// The settings of a training run. `Recipe::default()` is what `aither run`
/// uses: column `target`, 30 test rows, seed 7, 300 steps at rate 0.1.
#[derive(Clone, Debug, PartialEq)]
pub struct Recipe {
    /// Text column with the class of each row.
    pub target: String,
    /// Rows to hold out for the accuracy.
    pub test: usize,
    /// Seed of the split. Training itself uses no randomness.
    pub seed: u32,
    /// Number of updates from zero parameters.
    pub steps: usize,
    /// Learning rate per update.
    pub rate: f32,
}

impl Default for Recipe {
    fn default() -> Self {
        Self {
            target: "target".into(),
            test: 30,
            seed: 7,
            steps: 300,
            rate: 0.1,
        }
    }
}

impl Recipe {
    /// Train on every numeric column of `csv`. The result is not saved yet:
    /// call [`Run::save`]. It has the metrics `loss` (before each step) and
    /// `accuracy` (on the test rows), and parameters that let [`Run::verify`]
    /// repeat it later.
    ///
    /// ```
    /// use aither_track::{Outcome, Recipe};
    ///
    /// let csv = b"x,target\n0,low\n1,low\n8,high\n9,high\n";
    /// let recipe = Recipe { test: 1, ..Recipe::default() };
    /// let run = recipe.train("tiny", csv)?;
    /// assert_eq!(run.verify(csv)?.outcome, Outcome::Identical);
    /// # Ok::<(), aither_track::Error>(())
    /// ```
    pub fn train(&self, name: &str, csv: &[u8]) -> Result<Run, Error> {
        let frame = Frame::read_csv(csv)?;
        let labels = frame.codes(&self.target)?;
        if self.test == 0 || self.test >= labels.ids.len() {
            return Err(Error::Split);
        }
        let features = frame.numeric_tensor()?;
        let rows = split(&features, &labels.ids, self.test, self.seed)?;
        let config = Config {
            classes: labels.names.len(),
            steps: self.steps,
            rate: self.rate,
        };
        let fit = Model::fit(config, &rows.train)?;
        let accuracy = fit.model.accuracy(&rows.test)?;

        let mut run = Run::new(name.into(), fit.model)?;
        run.classes = labels.names.into_iter().map(String::from).collect();
        run.metrics.insert("loss".into(), fit.losses);
        run.metrics.insert("accuracy".into(), vec![accuracy]);
        let schema = frame.batch().schema();
        let columns: Vec<_> = schema
            .fields()
            .iter()
            .filter(|f| f.data_type().is_numeric())
            .map(|f| f.name())
            .collect();
        let tolerance = Tolerance::of_training(rows.train.len(), self.steps);
        let build = Build::current()?;
        run.params = [
            ("target", self.target.clone()),
            ("steps", self.steps.to_string()),
            ("rate", self.rate.to_string()),
            ("seed", self.seed.to_string()),
            ("test", self.test.to_string()),
            ("train", rows.train.len().to_string()),
            ("features", serde_json::to_string(&columns)?),
            ("data_sha256", sha256(csv)),
            ("split", SPLIT.into()),
            ("order", ORDER.into()),
            ("aither", build.aither),
            ("platform", build.platform),
            ("cpu", build.cpu),
            ("executable_blake3", build.executable),
            ("math_sha256", build.math),
            ("tolerance_abs", tolerance.absolute.to_string()),
            ("tolerance_rel", tolerance.relative.to_string()),
            ("tolerance_reason", tolerance.reason),
        ]
        .map(|(key, value)| (key.into(), value))
        .into();
        Ok(run)
    }

    /// The settings that a run recorded.
    pub fn of(run: &Run) -> Result<Self, Error> {
        Ok(Self {
            target: param(run, "target")?.into(),
            test: number(run, "test")?,
            seed: number(run, "seed")?,
            steps: number(run, "steps")?,
            rate: number(run, "rate")?,
        })
    }
}

fn param<'a>(run: &'a Run, key: &'static str) -> Result<&'a str, Error> {
    run.params
        .get(key)
        .map(String::as_str)
        .ok_or(Error::NotRecorded(key))
}

fn number<T: std::str::FromStr>(run: &Run, key: &'static str) -> Result<T, Error> {
    param(run, key)?
        .parse()
        .map_err(|_| Error::NotRecorded(key))
}

/// How far a repeated value may be from the recorded one:
/// `|a - b| <= absolute + relative * max(|a|, |b|)`.
#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct Tolerance {
    /// Allowed difference near zero.
    pub absolute: f32,
    /// Allowed difference in proportion to the larger value.
    pub relative: f32,
    /// Where the two numbers come from.
    pub reason: String,
}

impl Tolerance {
    fn of_training(rows: usize, steps: usize) -> Self {
        let bound = tolerance(rows, steps);
        Self {
            absolute: bound,
            relative: bound,
            reason: format!(
                "4 sqrt({rows} rows x {steps} steps) x 2^-23: exp and ln may differ by 4 units in \
                 the last place between math libraries (docs/numeric-checks.md)"
            ),
        }
    }

    fn recorded(run: &Run) -> Result<Self, Error> {
        let bound = |key| {
            number::<f32>(run, key).and_then(|x| {
                if x.is_finite() && x >= 0.0 {
                    Ok(x)
                } else {
                    Err(Error::Invalid("the tolerance must be finite, zero or more"))
                }
            })
        };
        Ok(Self {
            absolute: bound("tolerance_abs")?,
            relative: bound("tolerance_rel")?,
            reason: param(run, "tolerance_reason")?.into(),
        })
    }

    fn allows(&self, a: f32, b: f32) -> bool {
        // In f64, so that the comparison itself does not round.
        let (a, b) = (f64::from(a), f64::from(b));
        (a - b).abs() <= f64::from(self.absolute) + f64::from(self.relative) * a.abs().max(b.abs())
    }
}

/// Everything that can change the bits of a result: the program, the
/// platform, and the `exp` and `ln` of the system, which IEEE 754 leaves open.
#[derive(Debug, PartialEq)]
struct Build {
    aither: String,
    platform: String,
    cpu: String,
    executable: String,
    math: String,
}

impl Build {
    fn current() -> Result<Self, Error> {
        Ok(Self {
            aither: env!("CARGO_PKG_VERSION").into(),
            platform: env!("AITHER_PLATFORM").into(),
            cpu: cpu().into(),
            executable: executable()?,
            math: math(),
        })
    }

    fn recorded(run: &Run) -> Result<Self, Error> {
        Ok(Self {
            aither: param(run, "aither")?.into(),
            platform: param(run, "platform")?.into(),
            cpu: param(run, "cpu")?.into(),
            executable: param(run, "executable_blake3")?.into(),
            math: param(run, "math_sha256")?.into(),
        })
    }
}

/// SHA-256 in lowercase hexadecimal, as `sha256sum` prints it.
pub fn sha256(bytes: &[u8]) -> String {
    hex(Sha256::digest(bytes))
}

fn hex(digest: impl IntoIterator<Item = u8>) -> String {
    digest.into_iter().map(|b| format!("{b:02x}")).collect()
}

// glibc picks a variant of expf and logf by these features at startup.
fn cpu() -> &'static str {
    #[cfg(target_arch = "x86_64")]
    if std::is_x86_feature_detected!("fma") && std::is_x86_feature_detected!("avx2") {
        return "fma";
    }
    "baseline"
}

// The running program cannot change, so hash it once per process. BLAKE3,
// because a debug program has hundreds of megabytes and SHA-256 needs a
// second for that on a CPU without SHA instructions.
fn executable() -> Result<String, Error> {
    static DIGEST: OnceLock<String> = OnceLock::new();
    if let Some(digest) = DIGEST.get() {
        return Ok(digest.clone());
    }
    // On Linux this link is still right after an upgrade replaced the file.
    #[cfg(target_os = "linux")]
    let path = "/proc/self/exe";
    #[cfg(not(target_os = "linux"))]
    let path = std::env::current_exe()?;
    let mut hasher = blake3::Hasher::new();
    let mut file = File::open(path)?;
    let mut buffer = vec![0; 1 << 16];
    loop {
        let n = file.read(&mut buffer)?;
        if n == 0 {
            break;
        }
        hasher.update(&buffer[..n]);
    }
    let digest = hasher.finalize().to_hex().to_string();
    Ok(DIGEST.get_or_init(|| digest).clone())
}

// A sample of the two functions, over the ranges that training uses. It finds
// a different math library, but two libraries can agree on the whole sample.
fn math() -> String {
    const SAMPLES: u32 = 4096;
    let mut hasher = Sha256::new();
    for i in 1..=SAMPLES {
        let x = std::hint::black_box(i as f32 / SAMPLES as f32);
        hasher.update((-20.0 * x).exp().to_le_bytes());
        hasher.update(x.ln().to_le_bytes());
    }
    hex(hasher.finalize())
}

/// How a repeated run compares with the record.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Outcome {
    /// Every weight, bias, loss and accuracy has the same bits.
    Identical,
    /// Another build gave values within the recorded tolerance.
    WithinTolerance,
    /// The same build gave other bits, or another build left the tolerance.
    Different,
}

/// The result of [`Run::verify`].
#[derive(Debug, Serialize)]
pub struct Report {
    /// ID of the recorded run.
    pub run: String,
    /// The verdict.
    pub outcome: Outcome,
    /// Whether the record comes from this program on this kind of machine.
    /// If so, only identical bits are accepted.
    pub same_build: bool,
    /// The largest absolute difference between a recorded and a repeated
    /// value, or `None` if the shapes, metrics or class names do not match.
    pub largest_difference: Option<f64>,
    /// The tolerance in the record.
    pub tolerance: Tolerance,
    /// Recorded metrics that training does not compute, which were not checked.
    pub unchecked: Vec<String>,
}

impl Run {
    /// Train again from the recorded settings and compare the model, losses
    /// and accuracy. Fails if `csv` is not the recorded data, byte for byte,
    /// or if the run does not record enough to repeat it. A result that
    /// differs is not an error: look at [`Report::outcome`].
    pub fn verify(&self, csv: &[u8]) -> Result<Report, Error> {
        let recorded = param(self, "data_sha256")?;
        let actual = sha256(csv);
        if recorded != actual {
            return Err(Error::DataChanged {
                recorded: recorded.into(),
                actual,
            });
        }
        for (key, supported) in [("split", SPLIT), ("order", ORDER)] {
            let value = param(self, key)?;
            if value != supported {
                return Err(Error::Unsupported {
                    key,
                    value: value.into(),
                });
            }
        }
        let tolerance = Tolerance::recorded(self)?;
        let same_build = Build::recorded(self)? == Build::current()?;
        let repeated = Recipe::of(self)?.train(&self.name, csv)?;
        let (outcome, largest_difference) = compare(self, &repeated, same_build, &tolerance);
        let unchecked = self
            .metrics
            .keys()
            .filter(|key| !repeated.metrics.contains_key(*key))
            .cloned()
            .collect();
        Ok(Report {
            run: self.id.clone(),
            outcome,
            same_build,
            largest_difference,
            tolerance,
            unchecked,
        })
    }
}

fn compare(
    recorded: &Run,
    repeated: &Run,
    same_build: bool,
    tolerance: &Tolerance,
) -> (Outcome, Option<f64>) {
    let mut series = vec![
        (recorded.model.weights(), repeated.model.weights()),
        (recorded.model.biases(), repeated.model.biases()),
    ];
    for (key, values) in &repeated.metrics {
        // A missing metric does not match, even if it would be empty.
        let Some(other) = recorded.metrics.get(key) else {
            return (Outcome::Different, None);
        };
        series.push((other, values));
    }
    if recorded.classes != repeated.classes || series.iter().any(|(a, b)| a.len() != b.len()) {
        return (Outcome::Different, None);
    }
    let pairs = || series.iter().flat_map(|(a, b)| a.iter().zip(*b));
    let largest = pairs()
        .map(|(&a, &b)| (f64::from(a) - f64::from(b)).abs())
        .fold(0.0, f64::max);
    let outcome = if pairs().all(|(a, b)| a.to_bits() == b.to_bits()) {
        Outcome::Identical
    } else if !same_build && pairs().all(|(&a, &b)| tolerance.allows(a, b)) {
        Outcome::WithinTolerance
    } else {
        Outcome::Different
    };
    (outcome, Some(largest))
}

#[cfg(test)]
mod tests;
