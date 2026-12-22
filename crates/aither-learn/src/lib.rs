//! Full-batch softmax regression with deterministic row order and `f32` arithmetic.

use arrow::tensor::Float32Tensor;

/// Name of the row order that [`split`] produces. A run records it, so change
/// it when a seed no longer gives the same rows in the same order.
pub const SPLIT: &str = "lcg32-sort-1";

/// Name of the order in which [`Model::fit`] adds up `f32` values: one row
/// after another in the order of the split, and one feature after another in
/// each row, on a single thread. A run records it, so change it when the
/// order changes. The number of cores never affects a result.
pub const ORDER: &str = "rows-then-features-1";

/// How far [`Model::fit`] may end from the same training on another build, as
/// an absolute and also a relative difference: `4 sqrt(rows * steps)` times
/// `f32::EPSILON`.
///
/// IEEE 754 fixes every operation of the training except `exp` and `ln`. Two
/// math libraries that are each within 2 units in the last place differ by at
/// most 4. A parameter adds up one such term per row and step, and rounding
/// errors without a common sign grow as the square root of their number. This
/// is a stated tolerance and not a proved bound: it assumes features near 1 to
/// 10 and a learning rate at which training settles.
pub fn tolerance(rows: usize, steps: usize) -> f32 {
    let terms = rows as f64 * steps as f64;
    (4.0 * terms.max(1.0).sqrt() * f64::from(f32::EPSILON)) as f32
}

/// A training or prediction input is invalid, or training diverged.
#[derive(Debug, thiserror::Error, PartialEq)]
pub enum Error {
    /// Expected a row-major features matrix with aligned `f32` values.
    #[error("expected a row-major float32 matrix")]
    Matrix,
    /// Each row must have one label.
    #[error("feature row count does not match label count")]
    Labels,
    /// At least one row is required for training or evaluation.
    #[error("no examples")]
    NoRows,
    /// A feature row did not match the model.
    #[error("expected {expected} features, got {actual}")]
    Width {
        /// Model input dimension.
        expected: usize,
        /// Supplied input dimension.
        actual: usize,
    },
    /// A label is outside the configured class range.
    #[error("class {0} is outside the model's class range")]
    Class(u32),
    /// Parameters must have one bias and a nonempty weight row per class.
    #[error("invalid model dimensions")]
    Shape,
    /// A feature, parameter or computed score was infinite or NaN.
    #[error("non-finite features, parameters or scores")]
    NonFinite,
    /// The step size must be positive and finite.
    #[error("learning rate must be positive and finite")]
    Rate,
    /// The requested training buffers do not fit in memory.
    #[error("training buffers are too large")]
    Capacity,
}

/// A labelled row. The feature values stay in their original buffer.
#[derive(Debug, Clone, Copy)]
pub struct Example<'a> {
    /// Features in model input order.
    pub features: &'a [f32],
    /// Zero-based class number.
    pub label: u32,
}

/// A seeded partition of a labelled matrix.
pub struct Split<'a> {
    /// Rows used to compute gradients.
    pub train: Vec<Example<'a>>,
    /// Held-out rows, in shuffle order.
    pub test: Vec<Example<'a>>,
}

/// Assign each row its next wrapping LCG state, sort by unsigned key, then
/// hold out the first `test_rows` (or all rows if fewer). This reproduces
/// the original Iris split, including the order of the training reductions.
pub fn split<'a>(
    features: &'a Float32Tensor<'_>,
    labels: &[u32],
    test_rows: usize,
    mut seed: u32,
) -> Result<Split<'a>, Error> {
    let Some(&[rows, width]) = features.shape().map(Vec::as_slice) else {
        return Err(Error::Matrix);
    };
    if !features.is_row_major().map_err(|_| Error::Matrix)? {
        return Err(Error::Matrix);
    }
    if labels.len() != rows {
        return Err(Error::Labels);
    }
    let data: &[f32] =
        bytemuck::try_cast_slice(features.data().as_slice()).map_err(|_| Error::Matrix)?;
    let mut order: Vec<_> = (0..rows)
        .map(|index| {
            seed = seed.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
            (seed, index)
        })
        .collect();
    order.sort_unstable();
    let gather = |keys: &[(u32, usize)]| {
        keys.iter()
            .map(|&(_, i)| Example {
                features: &data[i * width..(i + 1) * width],
                label: labels[i],
            })
            .collect()
    };
    let (test, train) = order.split_at(test_rows.min(rows));
    Ok(Split {
        train: gather(train),
        test: gather(test),
    })
}

/// Full-batch gradient descent settings.
#[derive(Clone, Copy, Debug)]
pub struct Config {
    /// Number of output classes, including any absent from the training rows.
    pub classes: usize,
    /// Number of updates from zero parameters.
    pub steps: usize,
    /// Learning rate per update.
    pub rate: f32,
}

/// The result of training.
pub struct Fit {
    /// Parameters after the final update.
    pub model: Model,
    /// Mean cross-entropy before each update, starting at step zero.
    pub losses: Vec<f32>,
}

/// Class-major linear weights and one intercept per class.
#[derive(Debug, PartialEq)]
pub struct Model {
    weights: Vec<f32>,
    biases: Vec<f32>,
}

fn finite(values: &[f32]) -> Result<(), Error> {
    if values.iter().all(|v| v.is_finite()) {
        Ok(())
    } else {
        Err(Error::NonFinite)
    }
}

fn zeros(len: usize) -> Result<Vec<f32>, Error> {
    let mut values = Vec::new();
    values.try_reserve_exact(len).map_err(|_| Error::Capacity)?;
    values.resize(len, 0.0);
    Ok(values)
}

fn softmax(scores: &mut [f32]) {
    let max = scores.iter().copied().fold(f32::NEG_INFINITY, f32::max);
    let mut total = 0.0;
    for score in &mut *scores {
        *score = (*score - max).exp();
        total += *score;
    }
    let scale = total.recip();
    for score in scores {
        *score *= scale;
    }
}

fn argmax(scores: &[f32]) -> u32 {
    let mut best = 0;
    for i in 1..scores.len() {
        if scores[i] > scores[best] {
            best = i;
        }
    }
    best as u32
}

// Match the reference loss floor, without clipping the probabilities used
// by the gradient or returned to clients.
fn cross_entropy(probability: f32) -> f32 {
    -probability.max(1e-7).ln()
}

impl Model {
    /// Restore a classifier from `[classes, features]` weights and `[classes]` biases.
    pub fn from_parts(weights: Vec<f32>, biases: Vec<f32>) -> Result<Self, Error> {
        if biases.is_empty()
            || biases.len() > u32::MAX as usize
            || weights.is_empty()
            || !weights.len().is_multiple_of(biases.len())
        {
            return Err(Error::Shape);
        }
        finite(&weights)?;
        finite(&biases)?;
        Ok(Self { weights, biases })
    }

    /// Row-major weights, one row per class.
    pub fn weights(&self) -> &[f32] {
        &self.weights
    }
    /// One intercept per class.
    pub fn biases(&self) -> &[f32] {
        &self.biases
    }
    /// Input width.
    pub fn features(&self) -> usize {
        self.weights.len() / self.classes()
    }
    /// Number of output scores per row.
    pub fn classes(&self) -> usize {
        self.biases.len()
    }

    fn validate(&self, examples: &[Example<'_>]) -> Result<(), Error> {
        if examples.is_empty() {
            return Err(Error::NoRows);
        }
        for row in examples {
            self.check_width(row.features)?;
            if row.label as usize >= self.classes() {
                return Err(Error::Class(row.label));
            }
            finite(row.features)?;
        }
        Ok(())
    }

    fn check_width(&self, x: &[f32]) -> Result<(), Error> {
        if x.len() != self.features() {
            return Err(Error::Width {
                expected: self.features(),
                actual: x.len(),
            });
        }
        Ok(())
    }

    fn scores(&self, x: &[f32], output: &mut [f32]) -> Result<(), Error> {
        for ((score, weights), bias) in output
            .iter_mut()
            .zip(self.weights.chunks_exact(x.len()))
            .zip(&self.biases)
        {
            *score = weights.iter().zip(x).map(|(w, x)| w * x).sum::<f32>() + bias;
        }
        finite(output)
    }

    /// Compute the probability of each class for one row.
    pub fn probabilities(&self, row: &[f32]) -> Result<Vec<f32>, Error> {
        self.check_width(row)?;
        let mut scores = vec![0.0; self.classes()];
        self.scores(row, &mut scores)?;
        softmax(&mut scores);
        Ok(scores)
    }

    /// Return the winning class and probabilities in a single forward pass.
    pub fn classify(&self, row: &[f32]) -> Result<(u32, Vec<f32>), Error> {
        self.check_width(row)?;
        let mut scores = vec![0.0; self.classes()];
        self.scores(row, &mut scores)?;
        let class = argmax(&scores);
        softmax(&mut scores);
        Ok((class, scores))
    }

    /// Predict a class, preferring the lowest class number on ties.
    pub fn predict(&self, row: &[f32]) -> Result<u32, Error> {
        self.check_width(row)?;
        let mut scores = vec![0.0; self.classes()];
        self.scores(row, &mut scores)?;
        Ok(argmax(&scores))
    }

    /// Fraction of correct predictions on labelled rows.
    pub fn accuracy(&self, examples: &[Example<'_>]) -> Result<f32, Error> {
        self.validate(examples)?;
        let mut scores = vec![0.0; self.classes()];
        let mut hits = 0usize;
        for row in examples {
            self.scores(row.features, &mut scores)?;
            hits += usize::from(argmax(&scores) == row.label);
        }
        Ok(hits as f32 / examples.len() as f32)
    }

    /// Mean cross-entropy, with a `1e-7` probability floor as in training.
    pub fn loss(&self, examples: &[Example<'_>]) -> Result<f32, Error> {
        self.validate(examples)?;
        let mut scores = vec![0.0; self.classes()];
        let mut loss = 0.0;
        for row in examples {
            self.scores(row.features, &mut scores)?;
            softmax(&mut scores);
            loss += cross_entropy(scores[row.label as usize]);
        }
        Ok(loss / examples.len() as f32)
    }

    /// Train from zeros. Accumulate gradients in row order, reusing the same
    /// class scores and gradient buffers for all examples and steps.
    pub fn fit(config: Config, examples: &[Example<'_>]) -> Result<Fit, Error> {
        let width = examples.first().ok_or(Error::NoRows)?.features.len();
        let Config {
            classes,
            steps,
            rate,
        } = config;
        if width == 0 || classes == 0 || classes > u32::MAX as usize {
            return Err(Error::Shape);
        }
        if !rate.is_finite() || rate <= 0.0 {
            return Err(Error::Rate);
        }
        let count = width.checked_mul(classes).ok_or(Error::Capacity)?;
        let mut model = Self {
            weights: zeros(count)?,
            biases: zeros(classes)?,
        };
        model.validate(examples)?;
        let mut losses = Vec::new();
        losses
            .try_reserve_exact(steps)
            .map_err(|_| Error::Capacity)?;
        let mut dw = zeros(count)?;
        let mut db = zeros(classes)?;
        let mut p = zeros(classes)?;
        let scale = (examples.len() as f32).recip();
        for _ in 0..steps {
            dw.fill(0.0);
            db.fill(0.0);
            let mut loss = 0.0;
            for row in examples {
                model.scores(row.features, &mut p)?;
                softmax(&mut p);
                let target = row.label as usize;
                loss += cross_entropy(p[target]);
                p[target] -= 1.0;
                for ((gradient, bias), &diff) in dw.chunks_exact_mut(width).zip(&mut db).zip(&p) {
                    let delta = diff * scale;
                    *bias += delta;
                    for (g, x) in gradient.iter_mut().zip(row.features) {
                        *g += delta * x;
                    }
                }
            }
            losses.push(loss * scale);
            for (param, grad) in model
                .weights
                .iter_mut()
                .chain(&mut model.biases)
                .zip(dw.iter().chain(&db))
            {
                *param -= rate * grad;
                if !param.is_finite() {
                    return Err(Error::NonFinite);
                }
            }
        }
        Ok(Fit { model, losses })
    }
}
