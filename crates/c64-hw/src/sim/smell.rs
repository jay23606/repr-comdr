//! The technician's nose (#29): burnt parts and leaked electrolyte smell.
//! Our own simple model: what a part smells of follows from its faults and
//! from the hottest it has been on the bench.

use super::*;

/// What a sniff close to a part finds, strongest first.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub enum Smell {
    Nothing,
    /// Warm dust and flux: normal for a running board.
    WarmDust,
    /// Hot epoxy / plastic: a part well over 90 °C.
    HotPlastic,
    /// Leaked electrolyte from an electrolytic capacitor: fishy.
    Electrolyte,
    /// Acrid, burnt: a part that has cooked (over 150 °C, or a shorted chip
    /// the customer kept switching on).
    Burnt,
}

impl Smell {
    pub fn name(self) -> &'static str {
        match self {
            Smell::Nothing => "nothing",
            Smell::WarmDust => "warm_dust",
            Smell::HotPlastic => "hot_plastic",
            Smell::Electrolyte => "electrolyte",
            Smell::Burnt => "burnt",
        }
    }
}

/// A smell carries this far (mm, between part centres), faintly.
pub const SMELL_REACH_MM: f32 = 25.0;

impl Simulation {
    /// What this part itself smells of.
    fn own_smell(&self, c: &ComponentDef) -> Smell {
        if self.is_removed(&c.designator) {
            return Smell::Nothing;
        }
        let d = c.designator.as_str();
        let peak = self.peak_temps.get(d).copied().unwrap_or(AMBIENT_C);
        let now = self.part_temperature_now_c(d);
        let chip_short = is_chip(c.kind) && self.has_fault(d, |f| matches!(f, Fault::Short { .. }));
        let leaking = c.kind == ComponentKind::Capacitor
            && self.has_fault(d, |f| {
                matches!(f, Fault::Short { .. } | Fault::Leaky { .. })
            });
        if chip_short || peak >= 150.0 {
            Smell::Burnt
        } else if leaking {
            Smell::Electrolyte
        } else if now >= 90.0 {
            Smell::HotPlastic
        } else if now >= 55.0 {
            Smell::WarmDust
        } else {
            Smell::Nothing
        }
    }

    /// Every part on the board that smells of something, for a sniff over the
    /// whole board (#82).
    pub fn smells(&self) -> Vec<(&str, Smell)> {
        self.board
            .components
            .iter()
            .filter(|c| !c.off_board)
            .map(|c| (c.designator.as_str(), self.own_smell(c)))
            .filter(|(_, s)| *s != Smell::Nothing)
            .collect()
    }

    /// Sniff close to a part: its own smell, and whether it is strong (from
    /// the part itself) or faint (drifting over from a neighbour within
    /// [`SMELL_REACH_MM`]).
    pub fn sniff(&self, designator: &str) -> (Smell, bool) {
        let Some(here) = self.board.component(designator) else {
            return (Smell::Nothing, false);
        };
        let own = self.own_smell(here);
        let near = self
            .board
            .components
            .iter()
            .filter(|c| c.designator != designator && !c.off_board)
            .filter(|c| {
                let dx = c.pos_mm[0] - here.pos_mm[0];
                let dy = c.pos_mm[1] - here.pos_mm[1];
                (dx * dx + dy * dy).sqrt() <= SMELL_REACH_MM
            })
            .map(|c| self.own_smell(c))
            .max()
            .unwrap_or(Smell::Nothing);
        if near > own {
            (near, false)
        } else {
            (own, own != Smell::Nothing)
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::builtin;

    fn sim(faults: Vec<Fault>) -> Simulation {
        Simulation::new(builtin::board("250469").unwrap(), faults)
    }

    #[test]
    fn healthy_board_smells_of_nothing() {
        let mut s = sim(vec![]);
        s.set_power(true);
        s.run(20 * 50 * crate::machine::CYCLES_PER_FRAME);
        assert_eq!(s.sniff("U7").0.max(Smell::WarmDust), Smell::WarmDust);
        assert_eq!(s.sniff("C66"), (Smell::Nothing, false));
    }

    #[test]
    fn leaking_cap_and_shorted_chip_give_themselves_away() {
        let s = sim(vec![Fault::Short {
            component: "C66".into(),
        }]);
        assert_eq!(s.sniff("C66"), (Smell::Electrolyte, true));
        assert_eq!(s.smells(), [("C66", Smell::Electrolyte)]);
        let s = sim(vec![Fault::Short {
            component: "U1".into(),
        }]);
        assert_eq!(s.sniff("U1"), (Smell::Burnt, true));
        assert_eq!(s.sniff("U9").0, Smell::Nothing, "far away");
    }

    #[test]
    fn a_cooked_part_keeps_smelling_burnt_and_drifts_to_neighbours() {
        let mut s = sim(vec![]);
        s.peak_temps.insert("U9".into(), 180.0);
        assert_eq!(s.sniff("U9"), (Smell::Burnt, true));
        let near = s
            .board
            .components
            .iter()
            .find(|c| {
                let u9 = s.board.component("U9").unwrap();
                c.designator != "U9"
                    && !c.off_board
                    && (c.pos_mm[0] - u9.pos_mm[0]).hypot(c.pos_mm[1] - u9.pos_mm[1]) < 20.0
            })
            .map(|c| c.designator.clone());
        if let Some(n) = near {
            assert_eq!(s.sniff(&n), (Smell::Burnt, false), "{n} smells faintly");
        }
    }
}
