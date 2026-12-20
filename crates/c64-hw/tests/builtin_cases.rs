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
fn board_data_is_marked_unverified_until_checked() {
    // Guard against silently mixing real and guessed data: if someone marks a
    // component verified, it must at least carry pins.
    let b = builtin::board("250469").unwrap();
    for c in &b.components {
        if c.verified {
            assert!(!c.pins.is_empty(), "{} verified without pins", c.designator);
        }
    }
}
