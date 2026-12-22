use aither_learn::Model;
use proptest::prelude::*;
use tempfile::{TempDir, tempdir};

use super::*;

const STAGES: [Stage; 4] = [
    Stage::None,
    Stage::Staging,
    Stage::Production,
    Stage::Archived,
];

/// A runs directory with one run and its registry.
fn setup() -> (TempDir, Registry, String) {
    let dir = tempdir().unwrap();
    let id = save(dir.path(), 1.);
    let models = Registry::new(dir.path());
    (dir, models, id)
}

fn save(dir: &Path, weight: f32) -> String {
    let model = Model::from_parts(vec![weight, -1.], vec![0., 0.]).unwrap();
    let run = Run::new("small".into(), model).unwrap();
    run.save(dir).unwrap();
    run.id
}

fn message<T: fmt::Debug>(result: Result<T, Error>) -> String {
    result.unwrap_err().to_string()
}

proptest! {
    #![proptest_config(ProptestConfig::with_cases(24))]

    // The stages must match a plain list that applies the documented rules,
    // and reading the files again must give the same state.
    #[test]
    fn stages_follow_the_rules(moves in prop::collection::vec((0..5u32, 0..5usize), 1..24)) {
        let (_dir, models, id) = setup();
        let mut expected: Vec<Stage> = Vec::new();
        let mut changes = 0;
        for (version, stage) in moves {
            let Some(&to) = STAGES.get(stage) else {
                expected.push(Stage::None);
                changes += 1;
                let registered = models.register("m", &id).unwrap();
                prop_assert_eq!(registered.version as usize, expected.len());
                prop_assert_eq!(registered.stage, Stage::None);
                continue;
            };
            let index = (version as usize).wrapping_sub(1);
            let legal = expected.get(index).is_some_and(|&from| from != to);
            prop_assert_eq!(models.promote("m", version, to).is_ok(), legal);
            if legal {
                if matches!(to, Stage::Staging | Stage::Production) {
                    for stage in expected.iter_mut().filter(|s| **s == to) {
                        *stage = Stage::Archived;
                    }
                }
                expected[index] = to;
                changes += 1;
            }
        }
        if changes == 0 {
            prop_assert!(models.get("m").is_err());
            prop_assert!(models.names().unwrap().is_empty());
            return Ok(());
        }
        let entry = models.get("m").unwrap();
        prop_assert_eq!(entry.history.len(), changes);
        prop_assert!(entry.versions.iter().map(|v| v.stage).eq(expected.iter().copied()));
        for stage in [Stage::Staging, Stage::Production] {
            prop_assert!(expected.iter().filter(|s| **s == stage).count() <= 1);
        }
    }

    #[test]
    fn a_name_cannot_leave_the_registry(name in "[A-Za-z0-9./\\\\@ _-]{0,70}") {
        let (dir, models, id) = setup();
        let legal = !name.is_empty()
            && name.len() <= 64
            && !name.starts_with(['-', '_'])
            && name.chars().all(|c| "abcdefghijklmnopqrstuvwxyz0123456789-_".contains(c));
        prop_assert_eq!(models.register(&name, &id).is_ok(), legal);
        prop_assert_eq!(dir.path().join(DIR).exists(), legal);
        prop_assert_eq!(models.get(&name).is_ok(), legal);
    }
}

#[test]
fn versions_keep_their_run_and_its_lineage() {
    let (dir, models, first) = setup();
    let mut run = Run::load(dir.path(), None).unwrap();
    run.id.push('b');
    for (key, value) in [
        ("data_sha256", "d"),
        ("aither", "9"),
        ("executable_blake3", "e"),
    ] {
        run.params.insert(key.into(), value.into());
    }
    run.save(dir.path()).unwrap();
    let old = models.register("m", &first).unwrap();
    assert_eq!(old.lineage.data_sha256, None);
    let new = models.register("m", &run.id).unwrap().lineage;
    let known = [new.data_sha256, new.aither, new.executable_blake3];
    assert_eq!(known.map(Option::unwrap), ["d", "9", "e"]);
    let json = fs::read(dir.path().join(&run.id).join("run.json")).unwrap();
    assert_eq!(new.run_sha256, sha256(&json));

    assert_eq!(models.load("m@1").unwrap().1.id, first);
    assert_eq!(models.load("m@2").unwrap().1.id, run.id);
    // The bare name means production and never falls back to another version.
    assert!(message(models.load("m")).contains("no version in production"));
    models.promote("m", 2, Stage::Staging).unwrap();
    models.promote("m", 1, Stage::Production).unwrap();
    assert_eq!(models.load("m").unwrap().0.version, 1);
    assert_eq!(models.load("m@production").unwrap().0.version, 1);
    assert_eq!(models.load("m@staging").unwrap().0.version, 2);
    let change = models.promote("m", 2, Stage::Production).unwrap();
    let Event::Promote { from, archived, .. } = change else {
        panic!("{change:?}");
    };
    assert_eq!((from, archived), (Stage::Staging, Some(1)));
    assert_eq!(models.load("m").unwrap().0.version, 2);
    for bad in [
        "m@",
        "m@0",
        "m@3",
        "m@02",
        "m@+2",
        "m@none",
        "m@archived",
        "m@2@2",
        "x",
        "../m",
    ] {
        assert!(models.load(bad).is_err(), "{bad}");
    }
    assert!(models.register("m", "missing").is_err());
    assert_eq!(models.get("m").unwrap().versions.len(), 2);
}

#[test]
fn a_run_that_changed_after_registration_is_refused() {
    let (dir, models, id) = setup();
    models.register("m", &id).unwrap();
    let other = save(dir.path(), 2.);
    let model = |id: &str| dir.path().join(id).join("model.safetensors");
    fs::copy(model(&other), model(&id)).unwrap();
    assert!(Run::load(dir.path(), Some(&id)).is_ok());
    assert!(message(models.load("m@1")).contains("changed after it became m version 1"));
}

#[test]
fn a_crash_leaves_the_last_complete_state() {
    let (dir, models, id) = setup();
    // Before the first change: a directory, and a file that has no number.
    let path = dir.path().join(DIR).join("m");
    fs::create_dir_all(&path).unwrap();
    fs::write(path.join(".stage-1"), b"{\"event\":\"reg").unwrap();
    assert!(models.names().unwrap().is_empty());
    assert!(models.get("m").is_err() && models.promote("m", 1, Stage::Staging).is_err());

    models.register("m", &id).unwrap();
    fs::write(path.join(".stage-2"), b"").unwrap();
    assert_eq!(models.names().unwrap(), ["m"]);
    assert_eq!(models.get("m").unwrap().versions.len(), 1);
    assert_eq!(models.register("m", &id).unwrap().version, 2);
}

#[test]
fn damaged_files_are_reported_and_never_skipped() {
    let (dir, models, id) = setup();
    for _ in 0..3 {
        models.register("m", &id).unwrap();
    }
    models.promote("m", 1, Stage::Production).unwrap();
    let path = |number| dir.path().join(DIR).join("m").join(file_name(number));
    let good = fs::read(path(2)).unwrap();
    let promoted = fs::read(path(4)).unwrap();
    for bad in [
        b"".to_vec(),
        good[..good.len() / 2].to_vec(),
        fs::read(path(3)).unwrap(), // version 3 after version 1
        promoted.clone(),           // makes the real promotion a repeat
        vec![b' '; EVENT_LIMIT + 1],
    ] {
        fs::write(path(2), bad).unwrap();
        assert!(models.get("m").is_err());
        assert!(models.register("m", &id).is_err());
    }
    fs::remove_file(path(2)).unwrap();
    assert!(message(models.get("m")).contains("m/000002.json"));
    fs::write(path(2), &good).unwrap();
    assert!(models.get("m").is_ok());
    let text = String::from_utf8(promoted).unwrap();
    fs::write(path(4), text.replace("\"none\"", "\"staging\"")).unwrap();
    assert!(message(models.get("m")).contains("does not follow"));
}

#[test]
fn racing_threads_each_get_their_own_change() {
    let (_dir, models, id) = setup();
    let mut versions: Vec<u32> = std::thread::scope(|scope| {
        let tasks: Vec<_> = (0..8)
            .map(|_| {
                scope.spawn(|| {
                    let version = models.register("m", &id).unwrap().version;
                    models.promote("m", version, Stage::Production).unwrap();
                    // A reader never sees two versions in production or none.
                    let entry = models.get("m").unwrap();
                    let live = entry
                        .versions
                        .iter()
                        .filter(|v| v.stage == Stage::Production);
                    assert_eq!(live.count(), 1);
                    version
                })
            })
            .collect();
        tasks.into_iter().map(|task| task.join().unwrap()).collect()
    });
    versions.sort_unstable();
    assert_eq!(versions, (1..=8).collect::<Vec<_>>());
    assert_eq!(models.get("m").unwrap().history.len(), 16);
}
