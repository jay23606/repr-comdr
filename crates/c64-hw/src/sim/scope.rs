//! Oscilloscope (roadmap step 4): what a probe on a pin shows over time.
//!
//! Our own simple model on top of the simulation's levels, not a cycle
//! trace: rails are flat (a bridge output shows its 100 Hz ripple), 9 V AC
//! is a 50 Hz sine, clocks are square waves at their real frequency, a busy
//! bus line is a pseudo-random bit stream at the CPU clock, a floating input
//! sits near 1.4 V with noise.

use super::*;

/// PAL clocks on 250469 (Hz).
const PHI_HZ: f64 = 985_248.0;
const DOTCLK_HZ: f64 = 7_881_984.0;
const COLORCLK_HZ: f64 = 17_734_475.0;

/// One screen column of the trace: lowest and highest voltage seen in it.
pub type ScopeColumn = (f32, f32);

impl Simulation {
    /// Trace of the voltage on a pin over `window_s` seconds in `columns`
    /// columns, each the (min, max) seen during its time slice, like the
    /// envelope a real scope draws when the signal is faster than the
    /// timebase. Black probe on GND.
    pub fn scope(
        &self,
        designator: &str,
        pin: u8,
        window_s: f64,
        columns: usize,
    ) -> Result<Vec<ScopeColumn>, MeasureError> {
        let net = self.resolve_pin(designator, pin)?;
        let wave = self.waveform(&net, designator, pin)?;
        let dt = window_s / columns.max(1) as f64;
        const SUB: usize = 8;
        Ok((0..columns)
            .map(|i| {
                let t0 = i as f64 * dt;
                let mut lo = f32::INFINITY;
                let mut hi = f32::NEG_INFINITY;
                for k in 0..=SUB {
                    let v = wave(t0 + dt * k as f64 / SUB as f64);
                    lo = lo.min(v);
                    hi = hi.max(v);
                }
                // Faster than the slice: a square wave fills it.
                if let Some(f) = wave_freq(&net, self) {
                    if f * dt >= 1.0 {
                        lo = lo.min(LOGIC_LOW);
                        hi = hi.max(self.logic_high());
                    }
                }
                (lo, hi)
            })
            .collect())
    }

    fn logic_high(&self) -> f32 {
        (self.rail("+5V") - 0.3).max(0.0)
    }

    /// Voltage on the net as a function of time.
    fn waveform(
        &self,
        net: &str,
        designator: &str,
        pin: u8,
    ) -> Result<Box<dyn Fn(f64) -> f32>, MeasureError> {
        if !self.powered {
            return Ok(Box::new(|_| 0.0));
        }
        let kind = self.board.net(net).map(|n| n.kind);
        Ok(match kind {
            Some(NetKind::Gnd) => Box::new(|_| 0.0),
            Some(NetKind::Ac) => {
                let peak = self.rail(net) * std::f32::consts::SQRT_2;
                Box::new(move |t| {
                    peak * (std::f64::consts::TAU * f64::from(MAINS_HZ) * t).sin() as f32
                })
            }
            Some(NetKind::Dc) => {
                let v = self.measure_dc(designator, pin)?;
                let pp = self.bridge_ripple_pp(net, v);
                // Full-wave: recharge 100 times a second, linear discharge.
                Box::new(move |t| {
                    let phase = (t * 2.0 * f64::from(MAINS_HZ)).fract() as f32;
                    v + pp * (0.5 - phase)
                })
            }
            _ if matches!(net, "AUDIO" | "Q3_BASE" | "AUD_OUT")
                && self.net_level(net) == LogicLevel::Pulsing =>
            {
                // The SID's real output of the last 100 ms on its DC bias.
                let bias = self.measure_dc(designator, pin)?;
                let rec = self
                    .machine
                    .as_ref()
                    .map(Machine::recent_audio)
                    .unwrap_or_default();
                if rec.is_empty() {
                    Box::new(move |_| bias)
                } else {
                    Box::new(move |t| {
                        let i = (t * f64::from(crate::machine::AUDIO_RATE)) as usize % rec.len();
                        bias + 2.0 * rec[i]
                    })
                }
            }
            _ => {
                let high = self.logic_high();
                match self.net_level(net) {
                    LogicLevel::Low => Box::new(|_| LOGIC_LOW),
                    LogicLevel::High => Box::new(move |_| high),
                    LogicLevel::Floating => Box::new(|t| 1.42 + 0.08 * noise(t * 1e6)),
                    LogicLevel::Pulsing => match wave_freq(net, self) {
                        Some(f) => Box::new(move |t| {
                            if (t * f).fract() < 0.5 {
                                high
                            } else {
                                LOGIC_LOW
                            }
                        }),
                        None => Box::new(move |t| {
                            // Bus activity: one random bit per CPU cycle.
                            if noise((t * PHI_HZ).floor()) > 0.0 {
                                high
                            } else {
                                LOGIC_LOW
                            }
                        }),
                    },
                }
            }
        })
    }

    /// Peak-to-peak ripple on the output of a bridge rectifier: the
    /// difference between the rectified peak and the average, twice.
    fn bridge_ripple_pp(&self, net: &str, avg: f32) -> f32 {
        let Some(bridge) = self
            .board
            .components_of(ComponentKind::BridgeRectifier)
            .find(|c| c.pin_named("+").is_some_and(|p| p.net == net))
        else {
            return 0.0;
        };
        let vac = bridge
            .pins
            .iter()
            .find(|p| {
                self.board
                    .net(&p.net)
                    .is_some_and(|n| n.kind == NetKind::Ac)
            })
            .map_or(0.0, |p| self.rail(&p.net));
        let peak = vac * std::f32::consts::SQRT_2 - 2.0 * DIODE_DROP;
        (2.0 * (peak - avg)).clamp(0.0, peak.max(0.0))
    }
}

const LOGIC_LOW: f32 = 0.1;

/// Frequency of a clock net while it runs.
fn wave_freq(net: &str, sim: &Simulation) -> Option<f64> {
    if sim.net_level(net) != LogicLevel::Pulsing {
        return None;
    }
    match net {
        "PHI0" | "PHI2" => Some(PHI_HZ),
        "DOTCLK" => Some(DOTCLK_HZ),
        "COLORCLK" => Some(COLORCLK_HZ),
        _ => None,
    }
}

/// Deterministic noise in -1..1 for a time point (hash, no state).
fn noise(x: f64) -> f32 {
    let mut h = (x as i64 as u64).wrapping_mul(0x9E37_79B9_7F4A_7C15);
    h ^= h >> 29;
    h = h.wrapping_mul(0xBF58_476D_1CE4_E5B9);
    h ^= h >> 32;
    (h as u32 as f32 / u32::MAX as f32) * 2.0 - 1.0
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::builtin;

    fn on(faults: Vec<Fault>) -> Simulation {
        let mut s = Simulation::new(builtin::board("250469").unwrap(), faults);
        s.set_power(true);
        s.settle();
        s
    }

    fn span(tr: &[ScopeColumn]) -> (f32, f32) {
        tr.iter()
            .fold((f32::INFINITY, f32::NEG_INFINITY), |(a, b), (lo, hi)| {
                (a.min(*lo), b.max(*hi))
            })
    }

    #[test]
    fn clock_ac_and_rails() {
        let s = on(vec![]);
        let pin = |net: &str| {
            s.board
                .components
                .iter()
                .find_map(|c| {
                    c.pins
                        .iter()
                        .find(|p| p.net == net)
                        .map(|p| (c.designator.clone(), p.number))
                })
                .unwrap()
        };
        // PHI0 at 1 us/div (10 us window): about 10 periods, full swing.
        let (d, p) = pin("PHI0");
        let tr = s.scope(&d, p, 10e-6, 400).unwrap();
        let (lo, hi) = span(&tr);
        assert!(lo < 0.5 && hi > 4.5);
        let rising = tr
            .windows(2)
            .filter(|w| w[0].1 < 2.5 && w[1].1 > 2.5)
            .count();
        assert!((9..=11).contains(&rising), "{rising} periods");
        // 9 V AC: a sine of about 13.6 V peak.
        let (d, p) = pin("9VAC_CN");
        let (lo, hi) = span(&s.scope(&d, p, 40e-3, 400).unwrap());
        assert!(hi > 12.0 && lo < -12.0, "{lo}..{hi}");
        // +5 V: flat.
        let (d, p) = pin("+5V");
        let (lo, hi) = span(&s.scope(&d, p, 40e-3, 400).unwrap());
        assert!(hi - lo < 0.01 && lo > 4.8);
    }

    #[test]
    fn dried_filter_cap_shows_more_ripple() {
        let ripple = |faults| {
            let s = on(faults);
            let (lo, hi) = span(&s.scope("C63", 1, 40e-3, 400).unwrap());
            hi - lo
        };
        let good = ripple(vec![]);
        let dried = ripple(vec![Fault::Dried {
            component: "C63".into(),
            remaining: 0.2,
        }]);
        assert!(dried > good * 2.0, "{good} -> {dried}");
    }

    #[test]
    fn sid_output_shows_the_sound_test() {
        let mut s = Simulation::new(builtin::board("250469").unwrap(), vec![]);
        s.insert_cartridge(crate::machine::Cartridge::diagnostic())
            .unwrap();
        s.set_power(true);
        s.run(250 * crate::machine::CYCLES_PER_FRAME);
        let (lo, hi) = span(&s.scope("U9", 27, 10e-3, 200).unwrap());
        assert!(hi - lo > 0.3, "{lo}..{hi}");
    }

    #[test]
    fn powered_off_is_flat_zero() {
        let s = Simulation::new(builtin::board("250469").unwrap(), vec![]);
        assert!(
            s.scope("U6", 30, 1e-3, 50)
                .unwrap()
                .iter()
                .all(|c| *c == (0.0, 0.0))
        );
    }
}
