//! Sound synthesis for the SID (6581/8580), written from scratch for
//! repr-comdr from the published register description (MIT, no code from
//! reSID or other emulators).
//!
//! The model is deliberately simple: three voices with a 24-bit phase
//! accumulator, the four waveforms (combined waveforms = bitwise AND), the
//! test bit, a 23-bit noise LFSR, ADSR envelopes with the datasheet times
//! (linear segments), ring modulation, hard sync, the master volume and the
//! multimode filter. The filter is a two-integrator state-variable filter
//! whose integrators are set by the two external capacitors on CAP1A/B and
//! CAP2A/B (C70/C71 on 250469): a cutoff proportional to 1/C, so a wrong,
//! open, shorted or leaky capacitor changes the sound like on the real
//! board. Not modelled: the envelope rate counter bug, combined waveform
//! analogue behaviour, filter distortion and the differences between the
//! 6581 and 8580 output stages; the cutoff curve is the linear 8580 one.

/// PAL system clock (phi2), Hz.
pub const PAL_CLOCK_HZ: f64 = 985_248.0;

/// Filter capacitor the chip is designed for: 22 nF on the 8580 (the 6581
/// uses 470 pF; schematic 250469 Rev B note and the 8580 data sheet).
pub const NOMINAL_FILTER_PF: u32 = 22_000;

/// Cutoff range with the nominal capacitors, Hz, for FC = 0 and FC = 2047
/// (data sheet: 30 Hz to 12 kHz).
const FC_MIN_HZ: f64 = 30.0;
const FC_MAX_HZ: f64 = 12_000.0;

/// One of the two filter capacitors as the SID sees it on its pins.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum FilterCap {
    /// `pf` picofarads; `leak_ohms` a DC leakage across it (a cracked or
    /// contaminated ceramic). An open or missing capacitor is a few pF of
    /// stray capacitance.
    Present { pf: u32, leak_ohms: Option<u32> },
    /// Shorted: the integrator cannot hold a voltage.
    Shorted,
}

impl FilterCap {
    pub const NOMINAL: FilterCap = FilterCap::Present {
        pf: NOMINAL_FILTER_PF,
        leak_ohms: None,
    };
    /// What is left with the capacitor gone: pads and traces only.
    pub const STRAY: FilterCap = FilterCap::Present {
        pf: 5,
        leak_ohms: None,
    };
}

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
    caps: [FilterCap; 2],
    /// Filter state: band-pass and low-pass integrator outputs.
    bp: f64,
    lp: f64,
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
            caps: [FilterCap::NOMINAL; 2],
            bp: 0.0,
            lp: 0.0,
        }
    }

    /// The capacitors on CAP1A/CAP1B and CAP2A/CAP2B.
    pub fn set_filter_caps(&mut self, caps: [FilterCap; 2]) {
        self.caps = caps;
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
        let mode_vol = self.regs[0x18];
        let vol = f64::from(mode_vol & 0x0F) / 15.0;
        let voice3_off = mode_vol & 0x80 != 0;
        let route = self.regs[0x17] & 0x07;
        // Oscillators first, all three, so sync and ring modulation see
        // their source voice at the same moment. Voice i is synced and ring
        // modulated by voice i-1 (voice 1 by voice 3).
        let mut wrapped = [false; 3];
        for (i, wrap) in wrapped.iter_mut().enumerate() {
            let ctrl = self.regs[i * 7 + 4];
            let freq = self.freq(i);
            let v = &mut self.voices[i];
            if ctrl & 0x08 == 0 {
                let old = u64::from(v.acc);
                let new = old + u64::from(freq) * u64::from(cycles);
                // Noise is clocked on each rising edge of accumulator bit 19.
                let edges = ((new + 0x8_0000) >> 20) - ((old + 0x8_0000) >> 20);
                for _ in 0..edges.min(64) {
                    v.shift_noise();
                }
                *wrap = new > 0xFF_FFFF;
                v.acc = (new & 0xFF_FFFF) as u32;
            }
        }
        for i in 0..3 {
            let src = (i + 2) % 3;
            if self.regs[i * 7 + 4] & 0x02 != 0 && wrapped[src] {
                self.voices[i].acc = 0;
            }
        }
        let msb = [0, 1, 2].map(|i| self.voices[i].acc & 0x80_0000 != 0);
        let mut direct = 0.0;
        let mut filtered = 0.0;
        for i in 0..3 {
            let ctrl = self.regs[i * 7 + 4];
            let ad = self.regs[i * 7 + 5];
            let sr = self.regs[i * 7 + 6];
            let pw = self.pulse_width(i);
            let v = &mut self.voices[i];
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
            let wave = waveform(v, ctrl, pw, msb[(i + 2) % 3]);
            let out = wave.map_or(0.0, |w| (f64::from(w) - 2048.0) / 2048.0 * (v.env / 255.0));
            if route & (1 << i) != 0 {
                filtered += out;
            } else if !(i == 2 && voice3_off) {
                // 3OFF only disconnects voice 3 from the unfiltered path.
                direct += out;
            }
        }
        let mix = direct + self.filter(filtered, cycles, mode_vol);
        (mix / 3.0 * vol) as f32
    }

    /// Cutoff the chip aims for (Hz) with nominal capacitors.
    fn nominal_cutoff(&self) -> f64 {
        let fc = (u32::from(self.regs[0x15]) & 0x07) | (u32::from(self.regs[0x16]) << 3);
        FC_MIN_HZ + (FC_MAX_HZ - FC_MIN_HZ) * f64::from(fc) / 2047.0
    }

    /// One step of the state-variable filter over `cycles` clock cycles;
    /// returns the sum of the selected outputs (low, band, high pass).
    fn filter(&mut self, input: f64, cycles: u32, mode_vol: u8) -> f64 {
        let dt = f64::from(cycles.max(1)) / PAL_CLOCK_HZ;
        let base = self.nominal_cutoff();
        // Integrator gain per step and leakage (fraction lost per step).
        let integ = |cap: FilterCap| -> (f64, f64) {
            match cap {
                FilterCap::Shorted => (0.0, 1.0),
                FilterCap::Present { pf, leak_ohms } => {
                    let c = f64::from(pf.max(1));
                    let f = base * f64::from(NOMINAL_FILTER_PF) / c;
                    // Chamberlin coefficient; above ~1.4 the loop is
                    // unstable, a real integrator just stops filtering.
                    let g = (2.0 * (std::f64::consts::PI * f * dt).min(1.2).sin()).min(1.4);
                    let leak = leak_ohms
                        .map_or(0.0, |r| (dt / (f64::from(r.max(1)) * c * 1e-12)).min(1.0));
                    (g, leak)
                }
            }
        };
        let (g1, leak1) = integ(self.caps[0]);
        let (g2, leak2) = integ(self.caps[1]);
        // Resonance: Q from 0.707 (RES = 0) to ~2.3 (RES = 15).
        let res = f64::from(self.regs[0x17] >> 4);
        let damp = 1.0 / (0.707 + res / 15.0 * 1.6);
        let hp = input - self.lp - damp * self.bp;
        self.bp = (self.bp + g1 * hp) * (1.0 - leak1);
        self.lp = (self.lp + g2 * self.bp) * (1.0 - leak2);
        self.bp = self.bp.clamp(-4.0, 4.0);
        self.lp = self.lp.clamp(-4.0, 4.0);
        let mut out = 0.0;
        if mode_vol & 0x10 != 0 {
            out += self.lp;
        }
        if mode_vol & 0x20 != 0 {
            out += self.bp;
        }
        if mode_vol & 0x40 != 0 {
            out += hp;
        }
        out
    }

    /// Envelope level of voice `i` (0-255), as register $1C reads for voice 3.
    pub fn envelope(&self, i: usize) -> u8 {
        self.voices[i].env as u8
    }

    /// Register $1B (OSC3): the upper 8 bits of voice 3's waveform,
    /// before the envelope. No waveform selected reads 0.
    pub fn osc3(&self) -> u8 {
        let msb1 = self.voices[1].acc & 0x80_0000 != 0;
        let w = waveform(&self.voices[2], self.regs[18], self.pulse_width(2), msb1);
        (w.unwrap_or(0) >> 4) as u8
    }
}

/// 12-bit waveform of voice `v` with control register `ctrl`; several
/// selected = AND of them, none = `None`. `src_msb` is the accumulator MSB
/// of the ring modulation source voice.
fn waveform(v: &Voice, ctrl: u8, pw: u32, src_msb: bool) -> Option<u32> {
    let acc = v.acc;
    let mut wave: Option<u32> = None;
    let mut and = |w: u32| wave = Some(wave.map_or(w, |x| x & w));
    if ctrl & 0x10 != 0 {
        // Ring modulation: the source voice's MSB inverts the fold.
        let ring = ctrl & 0x04 != 0 && src_msb;
        let t = if (acc & 0x80_0000 != 0) != ring {
            !acc
        } else {
            acc
        };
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
    wave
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

    fn rms(x: &[f32]) -> f32 {
        (x.iter().map(|v| v * v).sum::<f32>() / x.len() as f32).sqrt()
    }

    /// Voice 1 sawtooth at ~3.5 kHz through the low pass at FC = `fc_hi`.
    fn filtered_tone(caps: [FilterCap; 2], fc_hi: u8) -> f32 {
        let mut s = Sid::new();
        s.set_filter_caps(caps);
        tone(&mut s, 0x20);
        s.write(0x01, 0xE8); // ~3.5 kHz
        s.write(0x16, fc_hi);
        s.write(0x17, 0x01); // voice 1 through the filter, no resonance
        s.write(0x18, 0x1F); // low pass, volume 15
        let out = render(&mut s, 8000);
        rms(&out[2000..])
    }

    #[test]
    fn low_pass_follows_the_cutoff() {
        let open = filtered_tone([FilterCap::NOMINAL; 2], 0xFF);
        let closed = filtered_tone([FilterCap::NOMINAL; 2], 0x08);
        assert!(closed < open * 0.2, "closed {closed} open {open}");
    }

    #[test]
    fn broken_filter_caps_change_the_sound() {
        let good = filtered_tone([FilterCap::NOMINAL; 2], 0x08);
        // Open C70/C71: a few pF of stray capacitance, the filter no longer
        // closes, the tone comes through.
        let open = filtered_tone([FilterCap::STRAY; 2], 0x08);
        assert!(open > good * 4.0, "open {open} good {good}");
        // Shorted: the integrators hold nothing, the low pass is silent.
        let short = filtered_tone([FilterCap::Shorted, FilterCap::NOMINAL], 0xFF);
        assert!(short < 0.01, "short {short}");
        // Heavy leak (1 k) acts like a short.
        let leaky = FilterCap::Present {
            pf: NOMINAL_FILTER_PF,
            leak_ohms: Some(1000),
        };
        assert!(filtered_tone([leaky, FilterCap::NOMINAL], 0xFF) < 0.05);
    }

    #[test]
    fn unfiltered_voices_ignore_the_caps() {
        let mut a = Sid::new();
        let mut b = Sid::new();
        b.set_filter_caps([FilterCap::Shorted; 2]);
        for s in [&mut a, &mut b] {
            tone(s, 0x20);
        }
        assert_eq!(render(&mut a, 3000), render(&mut b, 3000));
    }

    #[test]
    fn hard_sync_and_ring_modulation_change_the_wave() {
        let plain = {
            let mut s = Sid::new();
            tone(&mut s, 0x10);
            render(&mut s, 3000)
        };
        for bit in [0x02, 0x04] {
            let mut s = Sid::new();
            tone(&mut s, 0x10 | bit);
            s.write(0x0E, 0x00);
            s.write(0x0F, 0x07); // voice 3 at ~110 Hz as the source
            let out = render(&mut s, 3000);
            assert_ne!(out, plain, "bit {bit:#x}");
        }
    }
}
