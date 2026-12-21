//! Advice for a stuck player: "Call Petr" (#80).
//!
//! Every case lists its hints in the order of a good repair. Each hint leads
//! to one faulty part; the last one for a part names the fix. Petr looks at
//! the work log and the board and gives the first hint the player still
//! needs, so nobody pays to hear what they have already done.

use serde::Deserialize;

use crate::case::Case;
use crate::effort::Entry;
use crate::fault::Fault;

#[derive(Debug, Clone, Deserialize)]
pub struct Hint {
    /// The faulty part this hint leads to: not needed once that is repaired.
    pub to: String,
    /// Work log entries that show the player did this step already; one is
    /// enough. Whole words: "U5 pin 2" does not match "DC V U5 pin 24".
    /// Empty = only the repair itself makes the hint unnecessary.
    #[serde(default)]
    pub done: Vec<String>,
    pub say: String,
}

/// What Petr has to say; numbers are indices into [`Case::hints`].
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Advice {
    New(usize),
    /// Everything useful has been said: the step the player still owes.
    Again(usize),
    /// No fault left on the board.
    Fixed,
    /// A fault the case has no hint for (the player broke something else).
    NoIdea,
}

pub fn advise(case: &Case, faults: &[Fault], log: &[Entry], given: &[usize]) -> Advice {
    if faults.is_empty() {
        return Advice::Fixed;
    }
    let needed: Vec<usize> = (0..case.hints.len())
        .filter(|&i| {
            let to = &case.hints[i].to;
            // A later step to the same part shows this one is behind us too.
            faults.iter().any(|f| f.component() == to)
                && !case.hints[i..]
                    .iter()
                    .any(|h| h.to == *to && was_done(h, log))
        })
        .collect();
    match needed.iter().find(|i| !given.contains(i)) {
        Some(&i) => Advice::New(i),
        None => needed.first().map_or(Advice::NoIdea, |&i| Advice::Again(i)),
    }
}

fn was_done(hint: &Hint, log: &[Entry]) -> bool {
    hint.done
        .iter()
        .any(|d| log.iter().any(|e| has_words(&e.action, d)))
}

/// `words` stand in `text` next to each other, as whole words.
fn has_words(text: &str, words: &str) -> bool {
    let text: Vec<&str> = text.split_whitespace().collect();
    let words: Vec<&str> = words.split_whitespace().collect();
    !words.is_empty() && text.windows(words.len()).any(|w| w == words)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::builtin;
    use crate::effort::Ledger;

    fn case(id: &str) -> Case {
        builtin::case(id).unwrap()
    }

    /// The hint's text, for readable asserts.
    fn say(c: &Case, a: Advice) -> &str {
        match a {
            Advice::New(i) | Advice::Again(i) => &c.hints[i].say,
            _ => "",
        }
    }

    #[test]
    fn every_fault_of_every_case_has_hints_up_to_the_fix() {
        for c in builtin::cases() {
            for f in &c.faults {
                let last = c.hints.iter().rfind(|h| h.to == f.component());
                let last = last.unwrap_or_else(|| panic!("{}: no hint for {f:?}", c.id));
                assert!(last.done.is_empty(), "{}: the fix must stay open", c.id);
                assert!(last.say.contains(f.component()), "{}: {}", c.id, last.say);
            }
            let board = builtin::board(&c.board).unwrap();
            for h in &c.hints {
                assert!(c.faults.iter().any(|f| f.component() == h.to), "{}", c.id);
                // Pins named in `done` exist, else the step never counts.
                for d in &h.done {
                    let w: Vec<&str> = d.split_whitespace().collect();
                    if let Some(p) = w.iter().position(|w| *w == "pin") {
                        let pin = w[p + 1].parse().unwrap();
                        let part = board.component(w[p - 1]).unwrap();
                        assert!(part.pin(pin).is_some(), "{}: {d}", c.id);
                    }
                }
            }
        }
    }

    #[test]
    fn petr_follows_the_work_log() {
        let c = case("007_shorted_sid_supply_cap");
        let mut l = Ledger::new(100);
        let first = advise(&c, &c.faults, l.log(), &[]);
        assert_eq!(first, Advice::New(0));
        assert!(say(&c, first).contains("U9 pin 28"));
        l.charge("DC V U9 pin 28", 1);
        assert_eq!(advise(&c, &c.faults, l.log(), &[]), Advice::New(1));
        l.charge("Ohms C66 pin 1", 1);
        assert_eq!(advise(&c, &c.faults, l.log(), &[]), Advice::New(2));
        assert_eq!(advise(&c, &c.faults, l.log(), &[2]), Advice::Again(2));
        assert_eq!(advise(&c, &[], l.log(), &[2]), Advice::Fixed);
    }

    #[test]
    fn a_later_step_makes_the_earlier_ones_unnecessary() {
        let c = case("007_shorted_sid_supply_cap");
        let mut l = Ledger::new(100);
        l.charge("Magnify C66", 1);
        assert_eq!(advise(&c, &c.faults, l.log(), &[]), Advice::New(2));
    }

    #[test]
    fn a_repaired_part_moves_petr_on_to_the_next_fault() {
        let c = case("019_fuse_blows_again");
        assert_eq!(c.hints[0].to, "C63", "the short before the fuse");
        let left: Vec<Fault> = c
            .faults
            .iter()
            .filter(|f| f.component() != "C63")
            .cloned()
            .collect();
        let a = advise(&c, &left, &[], &[0]);
        assert!(say(&c, a).contains("Replace F1"));
    }

    #[test]
    fn words_match_whole() {
        assert!(has_words("DC V U5 pin 24", "U5 pin 24"));
        assert!(!has_words("DC V U5 pin 24", "U5 pin 2"));
        assert!(!has_words("Touch U10", "U1"));
    }
}
