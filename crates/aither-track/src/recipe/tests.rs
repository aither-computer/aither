use proptest::prelude::*;

use super::*;

const CSV: &[u8] = b"x,y,target\n0,1,low\n1,0,low\n8,9,high\n9,7,high\n2,1,low\n7,8,high\n";

fn recipe() -> Recipe {
    Recipe {
        test: 2,
        steps: 20,
        ..Recipe::default()
    }
}

fn trained() -> Run {
    recipe().train("small", CSV).unwrap()
}

/// The same run with other weights, as a different build might give.
fn shifted(run: Run, by: f32) -> Run {
    let mut weights = run.model.weights().to_vec();
    weights[0] += by;
    let model = Model::from_parts(weights, run.model.biases().to_vec()).unwrap();
    Run { model, ..run }
}

proptest! {
    #![proptest_config(ProptestConfig::with_cases(48))]

    #[test]
    fn a_saved_run_repeats_bit_for_bit(
        seed in any::<u32>(),
        test in 1..6usize,
        steps in 0..40usize,
        rate in 1e-4f32..0.5,
    ) {
        let dir = tempfile::tempdir().unwrap();
        let recipe = Recipe { target: "target".into(), test, seed, steps, rate };
        let run = recipe.train("small", CSV).unwrap();
        run.save(dir.path()).unwrap();
        let saved = Run::load(dir.path(), None).unwrap();
        prop_assert_eq!(Recipe::of(&saved).unwrap(), recipe);
        let report = saved.verify(CSV).unwrap();
        prop_assert_eq!(report.outcome, Outcome::Identical);
        prop_assert!(report.same_build);
        prop_assert_eq!(report.largest_difference, Some(0.));
    }

    #[test]
    fn any_changed_byte_of_the_data_is_found(at in 0..CSV.len(), flip in 1..=255u8) {
        let mut csv = CSV.to_vec();
        csv[at] ^= flip;
        let found = matches!(trained().verify(&csv), Err(Error::DataChanged { .. }));
        prop_assert!(found);
    }
}

#[test]
fn the_same_build_accepts_only_identical_bits() {
    let run = trained();
    let small = Tolerance::recorded(&run).unwrap().absolute / 2.;
    let report = shifted(run, small).verify(CSV).unwrap();
    assert!(report.same_build);
    assert_eq!(report.outcome, Outcome::Different);
    assert!(report.largest_difference.unwrap() > 0.);
}

#[test]
fn another_build_is_held_to_the_recorded_tolerance() {
    for key in [
        "aither",
        "platform",
        "cpu",
        "executable_blake3",
        "math_sha256",
    ] {
        for (shift, outcome) in [
            (0., Outcome::Identical),
            (0.5, Outcome::WithinTolerance),
            (100., Outcome::Different),
        ] {
            let mut run = trained();
            run.params.insert(key.into(), "other".into());
            let shift = shift * Tolerance::recorded(&run).unwrap().absolute;
            let report = shifted(run, shift).verify(CSV).unwrap();
            assert!(!report.same_build);
            assert_eq!(report.outcome, outcome, "{key} {shift}");
        }
    }
    let mut run = trained();
    run.params.insert("cpu".into(), "other".into());
    run.metrics.get_mut("loss").unwrap()[3] += 1.;
    assert_eq!(run.verify(CSV).unwrap().outcome, Outcome::Different);
}

#[test]
fn missing_or_renamed_parts_are_different_and_extra_metrics_are_listed() {
    let mut run = trained();
    run.metrics.insert("mine".into(), vec![1.]);
    let report = run.verify(CSV).unwrap();
    assert_eq!(report.outcome, Outcome::Identical);
    assert_eq!(report.unchecked, ["mine"]);

    run.metrics.get_mut("loss").unwrap().pop();
    let report = run.verify(CSV).unwrap();
    assert_eq!(report.outcome, Outcome::Different);
    assert_eq!(report.largest_difference, None);

    let mut run = trained();
    run.metrics.remove("accuracy");
    assert_eq!(run.verify(CSV).unwrap().outcome, Outcome::Different);

    let mut run = trained();
    run.classes.swap(0, 1);
    assert_eq!(run.verify(CSV).unwrap().outcome, Outcome::Different);
}

#[test]
fn a_record_that_cannot_be_checked_is_an_error() {
    // Without any one parameter there is no verdict. `features` and `train`
    // describe the run and follow from the others.
    let run = trained();
    for key in run
        .params
        .keys()
        .filter(|k| !["features", "train"].contains(&k.as_str()))
    {
        let mut run = trained();
        run.params.remove(key);
        assert!(
            matches!(run.verify(CSV), Err(Error::NotRecorded(k)) if k == key),
            "{key}"
        );
    }
    for (key, value) in [
        ("tolerance_abs", "inf"),
        ("tolerance_rel", "NaN"),
        ("tolerance_abs", "-1"),
    ] {
        let mut run = trained();
        run.params.insert(key.into(), value.into());
        assert!(matches!(run.verify(CSV), Err(Error::Invalid(_))));
    }
    for key in ["split", "order"] {
        let mut run = trained();
        run.params.insert(key.into(), "future".into());
        assert!(matches!(run.verify(CSV), Err(Error::Unsupported { .. })));
    }
    for test in [0, 6, 7] {
        let recipe = Recipe { test, ..recipe() };
        assert!(matches!(recipe.train("small", CSV), Err(Error::Split)));
    }
}

#[test]
fn digests_match_the_published_vector() {
    // FIPS 180-4, the message "abc".
    assert_eq!(
        sha256(b"abc"),
        "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
    );
}
