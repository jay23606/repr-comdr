//! Looking closely at a part under the magnifier (#39): visible damage.
//! Most faults are invisible (a dead chip looks like a good one); these are
//! the ones a technician can spot with a loupe.

use super::*;

impl Simulation {
    /// What the magnifier shows on a part: one line per visible defect,
    /// empty when it looks fine.
    pub fn inspect(&self, designator: &str) -> Vec<String> {
        let mut out = Vec::new();
        let Some(c) = self.board.component(designator) else {
            return out;
        };
        if self.is_removed(designator) {
            return out;
        }
        for f in self.faults.iter().filter(|f| f.component() == designator) {
            match f {
                Fault::ColdJoint { pin, .. } => out.push(format!(
                    "pin {pin}: dull grey joint with a hairline crack around the lead"
                )),
                Fault::OpenTrace { pin, .. } => out.push(format!(
                    "pin {pin}: hairline crack across the copper trace next to the pad"
                )),
                // Ceramics (below 1 uF here) crack instead of bulging.
                Fault::Open { .. } if is_ceramic(c) => {
                    out.push("hairline crack through the ceramic body".into())
                }
                Fault::Short { .. } | Fault::Leaky { .. } if is_ceramic(c) => {
                    out.push("small crack and a dark burn spot on the ceramic body".into())
                }
                Fault::Short { .. } | Fault::Leaky { .. } if c.kind == ComponentKind::Capacitor => {
                    out.push("top vent bulging, brown crusty residue at the base".into())
                }
                Fault::Dried { .. } => out.push("top slightly domed".into()),
                Fault::Open { .. } if c.kind == ComponentKind::Fuse => {
                    out.push("fuse element broken, inside darkened".into())
                }
                Fault::Short { .. } if is_chip(c.kind) => {
                    out.push("small brown discoloured spot on the package".into())
                }
                _ => {}
            }
        }
        let peak = self
            .peak_temps
            .get(designator)
            .copied()
            .unwrap_or(AMBIENT_C);
        if peak >= 150.0 && !out.iter().any(|l| l.contains("discoloured")) {
            out.push("package discoloured by heat".into());
        }
        out
    }
}

fn is_ceramic(c: &ComponentDef) -> bool {
    c.kind == ComponentKind::Capacitor && c.param("uf", 0.0) < 1.0
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::builtin;

    fn sim(faults: Vec<Fault>) -> Simulation {
        Simulation::new(builtin::board("250469").unwrap(), faults)
    }

    #[test]
    fn visible_and_invisible_faults() {
        let s = sim(vec![
            Fault::ColdJoint {
                component: "U11".into(),
                pin: 17,
            },
            Fault::Short {
                component: "C66".into(),
            },
            Fault::Dead {
                component: "U5".into(),
            },
            Fault::Open {
                component: "F1".into(),
            },
        ]);
        assert!(s.inspect("U11")[0].contains("pin 17"));
        assert!(s.inspect("C66")[0].contains("bulging"));
        assert!(s.inspect("F1")[0].contains("fuse"));
        assert!(s.inspect("U5").is_empty(), "a dead chip looks fine");
        assert!(s.inspect("U7").is_empty());
        let s = sim(vec![Fault::Open {
            component: "C71".into(),
        }]);
        assert!(s.inspect("C71")[0].contains("ceramic"));
    }
}
