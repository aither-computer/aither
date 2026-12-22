use proptest::prelude::*;
use tempfile::tempdir;

use super::*;

fn sample() -> Run {
    let model = Model::from_parts(vec![0.25, -1., 2., 1.], vec![-0., 0.5]).unwrap();
    Run::new("iris".into(), model).unwrap()
}

fn finite() -> impl Strategy<Value = f32> {
    any::<u32>()
        .prop_map(f32::from_bits)
        .prop_filter("finite", |x| x.is_finite())
}

fn bits(values: &[f32]) -> Vec<u32> {
    values.iter().map(|x| x.to_bits()).collect()
}

proptest! {
    #![proptest_config(ProptestConfig::with_cases(32))]

    #[test]
    fn round_trip(
        name in any::<String>(),
        setting in any::<String>(),
        weights in prop::collection::vec(finite(), 6),
        mut loss in prop::collection::vec(finite(), 0..64),
    ) {
        let dir = tempdir().unwrap();
        let model = Model::from_parts(weights, vec![-0., f32::from_bits(1)]).unwrap();
        let mut run = Run::new(name, model).unwrap();
        run.classes = vec!["\"red\",\n".into(), "藍".into()];
        run.params.insert("data\r\n".into(), setting);
        loss.extend([-0., f32::MAX, f32::MIN_POSITIVE, f32::from_bits(1)]);
        run.metrics.insert("loss".into(), loss);
        run.save(dir.path()).unwrap();
        let other = Run::load(dir.path(), None).unwrap();
        prop_assert_eq!(&run, &other);
        prop_assert_eq!(bits(run.model.weights()), bits(other.model.weights()));
        prop_assert_eq!(bits(run.model.biases()), bits(other.model.biases()));
        prop_assert_eq!(bits(&run.metrics["loss"]), bits(&other.metrics["loss"]));
    }
}

#[test]
fn latest_follows_publication_and_a_duplicate_cannot_change_either_run() {
    let dir = tempdir().unwrap();
    let mut first = sample();
    let second = sample();
    second.save(dir.path()).unwrap();
    first.save(dir.path()).unwrap();
    first.name = "overwrite".into();
    assert!(first.save(dir.path()).is_err());
    let latest = Run::load(dir.path(), None).unwrap();
    assert_eq!(latest.id, first.id);
    assert_eq!(latest.name, "iris");
    assert_eq!(Run::load(dir.path(), Some(&second.id)).unwrap(), second);
}

#[test]
fn competing_publishers_cannot_mix_records() {
    let dir = tempdir().unwrap();
    let first = sample();
    let mut second = sample();
    second.id.clone_from(&first.id);
    second.name = "other".into();
    second.model = Model::from_parts(vec![1., 2.], vec![0., 1.]).unwrap();
    let winner = std::thread::scope(|scope| {
        let other = scope.spawn(|| second.save(dir.path()));
        let saved = first.save(dir.path()).is_ok();
        assert_ne!(saved, other.join().unwrap().is_ok());
        if saved { &first } else { &second }
    });
    assert_eq!(&Run::load(dir.path(), None).unwrap(), winner);
}

#[test]
fn invalid_records_do_not_replace_latest() {
    let dir = tempdir().unwrap();
    let good = sample();
    good.save(dir.path()).unwrap();
    let mut run = sample();
    run.classes.push("only one".into());
    assert!(run.save(dir.path()).is_err());
    run.classes.clear();
    run.metrics.insert("loss".into(), vec![f32::NAN]);
    assert!(run.save(dir.path()).is_err());
    assert!(!dir.path().join(&run.id).exists());
    assert_eq!(Run::load(dir.path(), None).unwrap(), good);
}

#[test]
fn ids_are_checked_before_resolving_paths() {
    let dir = tempdir().unwrap();
    let mut run = sample();
    for id in [
        "",
        "..",
        "../escape",
        "/tmp",
        "a\\b",
        "a\nb",
        "latest",
        ".stage",
    ] {
        run.id = id.into();
        assert!(matches!(run.save(dir.path()), Err(Error::Invalid(_))));
        assert!(matches!(
            Run::load(dir.path(), Some(id)),
            Err(Error::Invalid(_))
        ));
        fs::write(dir.path().join("latest"), id).unwrap();
        assert!(matches!(
            Run::load(dir.path(), None),
            Err(Error::Invalid(_))
        ));
    }
}

#[test]
fn swapped_metadata_and_oversized_files_are_rejected() {
    let dir = tempdir().unwrap();
    let run = sample();
    run.save(dir.path()).unwrap();
    let path = dir.path().join(&run.id);
    let json = path.join(JSON);
    fs::write(&json, serde_json::to_vec(&sample()).unwrap()).unwrap();
    assert!(matches!(
        Run::load(dir.path(), None),
        Err(Error::Invalid(_))
    ));
    fs::write(&json, serde_json::to_vec(&run).unwrap()).unwrap();
    File::create(path.join(MODEL))
        .unwrap()
        .set_len(MODEL_LIMIT as u64 + 1)
        .unwrap();
    assert!(matches!(
        Run::load(dir.path(), None),
        Err(Error::Invalid(_))
    ));
    fs::remove_file(path.join(MODEL)).unwrap();
    File::create(json)
        .unwrap()
        .set_len(JSON_LIMIT as u64 + 1)
        .unwrap();
    assert!(matches!(
        Run::load(dir.path(), None),
        Err(Error::Invalid(_))
    ));
}

#[cfg(unix)]
#[test]
fn symlinks_to_real_artifacts_are_not_followed() {
    use std::os::unix::fs::symlink;

    let dir = tempdir().unwrap();
    let run = sample();
    run.save(dir.path()).unwrap();
    let elsewhere = tempdir().unwrap();
    let path = dir.path().join(&run.id);
    symlink(&path, elsewhere.path().join(&run.id)).unwrap();
    assert!(Run::load(elsewhere.path(), Some(&run.id)).is_err());
    let backup = path.join("backup");
    fs::rename(path.join(MODEL), &backup).unwrap();
    symlink(backup, path.join(MODEL)).unwrap();
    assert!(Run::load(dir.path(), None).is_err());
}

#[test]
fn tensors_must_match_the_classifier_schema_not_just_the_element_count() {
    for (dtype, shape) in [
        (Dtype::U32, vec![2, 2]),
        (Dtype::F32, vec![1, 4]),
        (Dtype::F32, vec![4]),
    ] {
        let tensors = [
            ("weights", TensorView::new(dtype, shape, &[0; 16]).unwrap()),
            (
                "biases",
                TensorView::new(Dtype::F32, vec![2], &[0; 8]).unwrap(),
            ),
        ];
        assert!(matches!(
            decode(&safetensors::serialize(tensors, None).unwrap()),
            Err(Error::Invalid(_))
        ));
    }
    let mut bytes = encode(&sample().model).unwrap();
    bytes.pop();
    assert!(decode(&bytes).is_err());
}
