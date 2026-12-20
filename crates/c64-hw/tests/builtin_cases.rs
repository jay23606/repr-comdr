use c64_hw::case::evaluate;
use c64_hw::{CaseOutcome, Symptoms, builtin};

#[test]
fn every_builtin_case_is_broken_and_fixable() {
    let cases = builtin::cases();
    assert!(!cases.is_empty());
    for case in cases {
        let mut sim = case
            .start()
            .unwrap_or_else(|| panic!("{}: unknown board", case.id));
        for f in &case.faults {
            assert!(
                sim.board().component(f.component()).is_some(),
                "{}: fault on unknown component {}",
                case.id,
                f.component()
            );
        }
        sim.set_power(true);
        assert_ne!(
            sim.symptoms(),
            Symptoms::HEALTHY,
            "{}: case must start broken",
            case.id
        );
        assert_ne!(evaluate(&sim), CaseOutcome::Fixed);

        sim.set_power(false);
        let to_replace: Vec<String> = case
            .faults
            .iter()
            .map(|f| f.component().to_string())
            .collect();
        for d in to_replace {
            sim.replace(&d).unwrap();
        }
        assert_eq!(
            evaluate(&sim),
            CaseOutcome::Fixed,
            "{}: replacing faulty parts must fix it",
            case.id
        );
    }
}

#[test]
fn every_component_cites_a_source() {
    // Board::from_toml already rejects unknown source keys and "verified"
    // entries with fewer than two sources; here: nothing comes from nowhere.
    let b = builtin::board("250469").unwrap();
    for c in &b.components {
        assert!(!c.sources.is_empty(), "{} has no source", c.designator);
    }
}

#[test]
fn every_case_cites_a_source() {
    for case in builtin::cases() {
        assert!(!case.sources.is_empty(), "{} has no source", case.id);
    }
}

#[test]
fn every_builtin_case_has_a_named_difficulty() {
    for case in builtin::cases() {
        assert!(
            c64_hw::case::difficulty_name(case.difficulty).is_some(),
            "{}: difficulty {} out of range",
            case.id,
            case.difficulty
        );
    }
}

#[test]
fn random_job_pool_falls_back_to_nearest_level() {
    use c64_hw::case::{DIFFICULTY_NAMES, ids_for_difficulty};
    let cases = builtin::cases();
    for level in 1..=DIFFICULTY_NAMES.len() as u8 {
        let ids = ids_for_difficulty(&cases, level);
        assert!(!ids.is_empty(), "level {level}: empty pool");
        let picked = builtin::case(&ids[0]).unwrap().difficulty;
        let exact = cases.iter().any(|c| c.difficulty == level);
        let lower_exists = cases.iter().any(|c| c.difficulty < level);
        if exact {
            assert!(
                ids.iter()
                    .all(|id| builtin::case(id).unwrap().difficulty == level)
            );
        } else if lower_exists {
            assert!(picked < level, "level {level}: should fall back down");
        } else {
            assert!(picked > level);
        }
    }
    assert!(ids_for_difficulty(&[], 3).is_empty());
}
