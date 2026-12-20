//! Sound synthesis for the SID (6581/8580), written from scratch for
//! repr-comdr from the published register description (MIT, no code from
//! reSID or other emulators).
//!
//! The model is deliberately simple: three voices with a 24-bit phase
//! accumulator, the four waveforms (combined waveforms = bitwise AND), the
//! test bit, a 23-bit noise LFSR, ADSR envelopes with the datasheet times
//! (linear segments) and the master volume. Not modelled: the filter, ring
//! modulation, hard sync, the envelope rate counter bug, analogue output
//! stage differences between 6581 and 8580.

/// PAL system clock (phi2), Hz.
pub const PAL_CLOCK_HZ: f64 = 985_248.0;

/// Attack time for a full 0 -> 255 sweep in ms, per register value (datasheet).
const ATTACK_MS: [f64; 16] = [
    2.0, 8.0, 16.0, 24.0, 38.0, 56.0, 68.0, 80.0, 100.0, 250.0, 500.0, 800.0, 1000.0, 3000.0,
    5000.0, 8000.0,
];
/// Decay and release take three times as long as attack.
const DECAY_FACTOR: f64 = 3.0;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Stage {
    Attack,
    DecaySustain,
    Release,
}

#[derive(Clone, Debug)]
struct Voice {
    acc: u32,
    lfsr: u32,
    env: f64,
    stage: Stage,
}

impl Voice {
    fn new() -> Self {
        Voice {
            acc: 0,
            lfsr: 0x7F_FFF8,
            env: 0.0,
            stage: Stage::Release,
        }
    }

    fn noise_out(&self) -> u32 {
        let l = self.lfsr;
        let bit = |n: u32, to: u32| ((l >> n) & 1) << to;
        (bit(20, 11)
            | bit(18, 10)
            | bit(14, 9)
            | bit(11, 8)
            | bit(9, 7)
            | bit(5, 6)
            | bit(2, 5)
            | bit(0, 4))
            & 0xFFF
    }

    fn shift_noise(&mut self) {
        let fb = ((self.lfsr >> 22) ^ (self.lfsr >> 17)) & 1;
        self.lfsr = ((self.lfsr << 1) | fb) & 0x7F_FFFF;
    }
}

/// SID sound generator. Feed it register writes, clock it, read samples.
#[derive(Clone, Debug)]
pub struct Sid {
    regs: [u8; 32],
    voices: [Voice; 3],
}

impl Default for Sid {
    fn default() -> Self {
        Self::new()
    }
}

impl Sid {
    pub fn new() -> Self {
        Sid {
            regs: [0; 32],
            voices: [Voice::new(), Voice::new(), Voice::new()],
        }
    }

    /// A CPU write to SID register `reg` (0-31).
    pub fn write(&mut self, reg: u8, val: u8) {
        let reg = (reg & 0x1F) as usize;
        if reg < 21 && reg % 7 == 4 {
            let v = &mut self.voices[reg / 7];
            let old_gate = self.regs[reg] & 1 != 0;
            let gate = val & 1 != 0;
            if gate && !old_gate {
                v.stage = Stage::Attack;
            } else if !gate && old_gate {
                v.stage = Stage::Release;
            }
            if val & 0x08 != 0 {
                v.acc = 0; // test bit holds the oscillator at zero
            }
        }
        self.regs[reg] = val;
    }

    fn freq(&self, i: usize) -> u32 {
        u32::from(self.regs[i * 7]) | (u32::from(self.regs[i * 7 + 1]) << 8)
    }

    fn pulse_width(&self, i: usize) -> u32 {
        u32::from(self.regs[i * 7 + 2]) | ((u32::from(self.regs[i * 7 + 3]) & 0x0F) << 8)
    }

    /// Advance by `cycles` clock cycles and return the output sample, -1..1.
    pub fn clock(&mut self, cycles: u32) -> f32 {
        let vol = f64::from(self.regs[0x18] & 0x0F) / 15.0;
        let voice3_off = self.regs[0x18] & 0x80 != 0;
        let mut mix = 0.0;
        for i in 0..3 {
            let ctrl = self.regs[i * 7 + 4];
            let ad = self.regs[i * 7 + 5];
            let sr = self.regs[i * 7 + 6];
            let freq = self.freq(i);
            let pw = self.pulse_width(i);
            let v = &mut self.voices[i];
            // Oscillator.
            if ctrl & 0x08 == 0 {
                let old = u64::from(v.acc);
                let new = old + u64::from(freq) * u64::from(cycles);
                // Noise is clocked on each rising edge of accumulator bit 19.
                let edges = ((new + 0x8_0000) >> 20) - ((old + 0x8_0000) >> 20);
                for _ in 0..edges.min(64) {
                    v.shift_noise();
                }
                v.acc = (new & 0xFF_FFFF) as u32;
            }
            // Envelope.
            let ms_per_cycle = 1000.0 / PAL_CLOCK_HZ * f64::from(cycles);
            match v.stage {
                Stage::Attack => {
                    v.env += 255.0 * ms_per_cycle / ATTACK_MS[(ad >> 4) as usize];
                    if v.env >= 255.0 {
                        v.env = 255.0;
                        v.stage = Stage::DecaySustain;
                    }
                }
                Stage::DecaySustain => {
                    let sustain = f64::from(sr >> 4) * 17.0;
                    let step =
                        255.0 * ms_per_cycle / (ATTACK_MS[(ad & 0x0F) as usize] * DECAY_FACTOR);
                    v.env = (v.env - step).max(sustain.min(v.env));
                }
                Stage::Release => {
                    let step =
                        255.0 * ms_per_cycle / (ATTACK_MS[(sr & 0x0F) as usize] * DECAY_FACTOR);
                    v.env = (v.env - step).max(0.0);
                }
            }
            // Waveform, 12 bits; several selected = AND of them.
            let acc = v.acc;
            let mut wave: Option<u32> = None;
            let mut and = |w: u32| wave = Some(wave.map_or(w, |x| x & w));
            if ctrl & 0x10 != 0 {
                let msb = acc & 0x80_0000 != 0;
                let t = if msb { !acc } else { acc };
                and((t >> 11) & 0xFFF);
            }
            if ctrl & 0x20 != 0 {
                and(acc >> 12);
            }
            if ctrl & 0x40 != 0 {
                and(if (acc >> 12) >= pw { 0xFFF } else { 0 });
            }
            if ctrl & 0x80 != 0 {
                and(v.noise_out());
            }
            if i == 2 && voice3_off {
                continue;
            }
            if let Some(w) = wave {
                mix += (f64::from(w) - 2048.0) / 2048.0 * (v.env / 255.0);
            }
        }
        (mix / 3.0 * vol) as f32
    }

    /// Envelope level of voice `i` (0-255), as register $1C reads for voice 3.
    pub fn envelope(&self, i: usize) -> u8 {
        self.voices[i].env as u8
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn tone(sid: &mut Sid, wave: u8) {
        sid.write(0x18, 0x0F);
        sid.write(0x00, 0x00);
        sid.write(0x01, 0x1D); // ~440 Hz at the PAL clock
        sid.write(0x02, 0x00);
        sid.write(0x03, 0x08);
        sid.write(0x05, 0x00); // attack 2 ms, decay 6 ms
        sid.write(0x06, 0xF0); // sustain full
        sid.write(0x04, wave | 1);
    }

    fn render(sid: &mut Sid, n: usize) -> Vec<f32> {
        (0..n).map(|_| sid.clock(22)).collect()
    }

    #[test]
    fn silent_without_gate_or_volume() {
        let mut s = Sid::new();
        assert!(render(&mut s, 1000).iter().all(|x| *x == 0.0));
        tone(&mut s, 0x20);
        s.write(0x18, 0);
        assert!(render(&mut s, 1000).iter().all(|x| *x == 0.0));
    }

    #[test]
    fn sawtooth_has_the_programmed_pitch() {
        let mut s = Sid::new();
        tone(&mut s, 0x20);
        let out = render(&mut s, 44_000); // ~1 s at 22 cycles per sample
        let wraps = out.windows(2).filter(|w| w[1] < w[0] - 0.1).count();
        // freq 0x1D00 = 7424 -> 7424 * 985248 / 2^24 = 436 Hz.
        assert!((420..=450).contains(&wraps), "{wraps} periods");
        let peak = out.iter().fold(0.0f32, |m, x| m.max(x.abs()));
        assert!(peak > 0.25 && peak <= 0.34, "peak {peak}");
    }

    #[test]
    fn envelope_attacks_sustains_and_releases() {
        let mut s = Sid::new();
        tone(&mut s, 0x10);
        s.write(0x06, 0x80); // sustain 8 -> 136
        render(&mut s, 2000);
        assert_eq!(s.envelope(0), 136);
        s.write(0x04, 0x10); // gate off, release 6 ms
        render(&mut s, 1000);
        assert_eq!(s.envelope(0), 0);
    }

    #[test]
    fn noise_and_pulse_produce_sound() {
        for wave in [0x40, 0x80, 0x10] {
            let mut s = Sid::new();
            tone(&mut s, wave);
            let out = render(&mut s, 4000);
            let distinct = out
                .iter()
                .map(|x| (x * 1000.0) as i32)
                .collect::<std::collections::BTreeSet<_>>();
            assert!(distinct.len() >= 2, "wave {wave:#x}");
        }
    }

    #[test]
    fn test_bit_stops_the_oscillator() {
        let mut s = Sid::new();
        tone(&mut s, 0x20 | 0x08);
        let out = render(&mut s, 1000);
        assert!(out.windows(2).skip(500).all(|w| w[0] == w[1]));
    }
}
