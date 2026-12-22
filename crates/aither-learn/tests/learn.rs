//! Independent analytic checks and the two reference Iris configurations.
use aither_data::Frame;
use aither_learn::{Config, Error, Example, Model, split};
use arrow::{buffer::Buffer, tensor::Float32Tensor};
use proptest::prelude::*;

const TWO: [Example; 2] = [
    Example {
        features: &[1., 0.],
        label: 0,
    },
    Example {
        features: &[0., 1.],
        label: 1,
    },
];
const CONFIG: Config = Config {
    classes: 2,
    steps: 1,
    rate: 1.,
};

fn close(actual: &[f32], expected: &[f32]) {
    assert_eq!(actual.len(), expected.len());
    for (&x, &y) in actual.iter().zip(expected) {
        assert!(
            (x - y).abs() <= f32::EPSILON * (1. + x.abs().max(y.abs())),
            "{x} != {y}"
        );
    }
}

#[test]
fn analytic_step_and_pre_update_loss() {
    let fit = Model::fit(CONFIG, &TWO).unwrap();
    close(fit.model.weights(), &[0.25, -0.25, -0.25, 0.25]);
    close(fit.model.biases(), &[0., 0.]);
    close(&fit.losses, &[std::f32::consts::LN_2]);
    close(&[fit.model.loss(&TWO).unwrap()], &[0.474077]);
    let second = Model::fit(Config { steps: 2, ..CONFIG }, &TWO).unwrap();
    close(&second.losses, &[std::f32::consts::LN_2, 0.474077]);
    let (winner, p) = fit.model.classify(TWO[0].features).unwrap();
    assert_eq!(winner, 0);
    close(&p, &[0.62245935, 0.37754068]);
    assert_eq!(fit.model.predict(TWO[1].features).unwrap(), 1);
}

#[test]
fn stable_probabilities_ties_and_zero_steps() {
    let model = Model::from_parts(vec![1., 2., 3.], vec![1000.; 3]).unwrap();
    close(
        &model.probabilities(&[1.]).unwrap(),
        &[0.09003057, 0.24472847, 0.66524094],
    );
    let fit = Model::fit(Config { steps: 0, ..CONFIG }, &TWO).unwrap();
    assert!(fit.losses.is_empty());
    assert_eq!(fit.model.classify(&[1., 2.]).unwrap(), (0, vec![0.5, 0.5]));
    let tie = Model::from_parts(vec![1., 7., 2., 7.], vec![0.; 4]).unwrap();
    assert_eq!(tie.predict(&[1.]).unwrap(), 1);
}

#[test]
fn rejects_bad_shapes_classes_rates_and_nonfinite_numbers() {
    assert!(matches!(Model::fit(CONFIG, &[]), Err(Error::NoRows)));
    assert!(matches!(
        Model::fit(
            Config {
                classes: 1,
                ..CONFIG
            },
            &TWO
        ),
        Err(Error::Class(1))
    ));
    let short = Example {
        features: &[1.],
        label: 0,
    };
    assert!(matches!(
        Model::fit(CONFIG, &[TWO[0], short]),
        Err(Error::Width { .. })
    ));
    for rate in [0., -1., f32::NAN, f32::INFINITY] {
        assert!(matches!(
            Model::fit(Config { rate, ..CONFIG }, &TWO),
            Err(Error::Rate)
        ));
    }
    for (w, b) in [
        (vec![], vec![]),
        (vec![1.; 3], vec![0.; 2]),
        (vec![1.], vec![]),
    ] {
        assert_eq!(Model::from_parts(w, b), Err(Error::Shape));
    }
    assert_eq!(
        Model::from_parts(vec![f32::NAN], vec![0.]),
        Err(Error::NonFinite)
    );
    let model = Model::fit(CONFIG, &TWO).unwrap().model;
    assert_eq!(model.loss(&[]), Err(Error::NoRows));
    assert_eq!(model.accuracy(&[]), Err(Error::NoRows));
    assert!(matches!(model.predict(&[0.]), Err(Error::Width { .. })));
    assert_eq!(
        model.probabilities(&[1., f32::INFINITY]),
        Err(Error::NonFinite)
    );
    assert!(matches!(
        Model::fit(
            Config {
                rate: f32::MAX,
                ..CONFIG
            },
            &[Example {
                features: &[10.],
                label: 0
            }]
        ),
        Err(Error::NonFinite)
    ));
}

#[test]
fn split_matches_unsigned_lcg_order_and_rejects_non_matrices() {
    let x = Float32Tensor::try_new(
        Buffer::from_vec(vec![0f32; 5]),
        Some(vec![5, 1]),
        None,
        None,
    )
    .unwrap();
    assert!(matches!(split(&x, &[1], 1, 0), Err(Error::Labels)));
    let rows = split(&x, &[0, 1, 2, 3, 4], 2, 0).unwrap();
    assert_eq!(
        rows.test.iter().map(|r| r.label).collect::<Vec<_>>(),
        [0, 1]
    );
    assert_eq!(
        rows.train.iter().map(|r| r.label).collect::<Vec<_>>(),
        [4, 3, 2]
    );
    let vector =
        Float32Tensor::try_new(Buffer::from_vec(vec![1f32; 2]), Some(vec![2]), None, None).unwrap();
    let col =
        Float32Tensor::new_column_major(Buffer::from_vec(vec![1f32; 4]), Some(vec![2, 2]), None)
            .unwrap();
    for bad in [vector, col] {
        assert!(matches!(split(&bad, &[0, 1], 1, 0), Err(Error::Matrix)));
    }
}

proptest! {
    #[test]
    fn split_is_a_reproducible_partition(seed in any::<u32>(), count in 0..64usize) {
        let values: Vec<_> = (0..50).map(|i|i as f32).collect();
        let x = Float32Tensor::try_new(Buffer::from_vec(values),Some(vec![50,1]),None,None).unwrap();
        let labels: Vec<_> = (0..50).collect();
        let rows = split(&x,&labels,count,seed).unwrap();
        prop_assert_eq!(rows.test.len(),count.min(50));
        let mut order: Vec<_> = rows.test.iter().chain(&rows.train).map(|r| {
            assert_eq!(r.features,[r.label as f32]);
            r.label
        }).collect();
        let again = split(&x,&labels,0,seed).unwrap();
        prop_assert!(again.train.iter().map(|r|r.label).eq(order.iter().copied()));
        order.sort_unstable();
        prop_assert_eq!(order,labels);
    }
}

#[test]
fn both_iris_runs_match_the_reference_holdout() {
    let frame = Frame::read_csv(include_bytes!("../../../examples/iris.csv")).unwrap();
    let x = frame.numeric_tensor().unwrap();
    let labels = frame.codes("target").unwrap();
    let rows = split(&x, &labels.ids, 30, 7).unwrap();
    assert_eq!((rows.train.len(), rows.test.len()), (120, 30));
    // Independent held-out sequence from the original run recorder.
    assert!(rows.test.iter().map(|r| r.label).eq([
        1, 2, 2, 2, 0, 1, 0, 2, 2, 0, 2, 0, 2, 0, 2, 0, 0, 0, 2, 1, 0, 1, 1, 1, 0, 2, 2, 2, 1, 1
    ]));
    for steps in [300, 500] {
        let config = Config {
            classes: 3,
            steps,
            rate: 0.1,
        };
        let fit = Model::fit(config, &rows.train).unwrap();
        assert_eq!(fit.losses.len(), steps);
        assert!(fit.losses.iter().all(|x| x.is_finite()));
        assert!(fit.losses[steps - 1] < fit.losses[0]);
        assert_eq!(fit.model.accuracy(&rows.test).unwrap(), 1.0);
        if steps == 500 {
            // Allow rounding in 120-term reductions and platform exp/log.
            assert!(
                (fit.losses[499] - 0.18301548).abs() < 120. * f32::EPSILON,
                "{}",
                fit.losses[499]
            );
            let again = Model::fit(config, &rows.train).unwrap();
            assert_eq!(fit.model, again.model);
            assert_eq!(fit.losses, again.losses);
            let other = split(&x, &labels.ids, 30, 8).unwrap();
            assert_ne!(fit.model, Model::fit(config, &other.train).unwrap().model);
        }
    }
}
