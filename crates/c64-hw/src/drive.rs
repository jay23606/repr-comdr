//! A 1541-II on the serial bus (issue #106).
//!
//! The drive's own computer is not emulated: Commodore's DOS ROM cannot ship
//! with the game. Instead this is our own implementation of what the drive
//! does on the wires, clock cycle by clock cycle: ATN, CLK and DATA with the
//! documented handshakes and timing. The C64 side is always the real KERNAL
//! talking through CIA 2, so LOAD, SAVE, OPEN and the rest work unmodified.
//! Fast loaders, which upload their own code into the drive, do not.

use crate::d64::{Disk, DiskError, FileType};

/// Levels on the serial bus as one side pulls them; `true` = pulled low.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct Pulls {
    pub atn: bool,
    pub clk: bool,
    pub data: bool,
}

/// Cycles (about 1 µs each).
const EOI_WAIT: u64 = 250;
const EOI_ACK: u64 = 80;
const BIT: u64 = 75;
const TURNAROUND: u64 = 100;
/// The motor gets up to speed and the head finds the track.
const SPIN_UP: u64 = 500_000;
/// It keeps turning for a while after the last access.
const SPIN_DOWN: u64 = 2_000_000;
/// The self test after power-on, with the drive light on.
const SELF_TEST: u64 = 1_200_000;
const BLINK: u64 = 250_000;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum State {
    /// Lines released, nothing to say.
    Idle,
    /// ATN went low: wait for the C64 to take CLK.
    AtnStart,
    /// Listener: holding DATA until the talker is ready to send.
    RxHold,
    /// Listener ready; the first bit follows, or silence = last byte (EOI).
    RxReady,
    RxEoiAck,
    /// Waiting for CLK high (a valid bit), then low again.
    RxBit,
    RxBitDone,
    /// ATN is over and we talk: wait for the C64 to let CLK go.
    Turnaround,
    /// Talker: CLK held until the next byte is ready.
    TxGap,
    TxWaitListener,
    /// Last byte: silence until the listener has pulsed DATA.
    TxEoiLow,
    TxEoiHigh,
    TxStart,
    TxBitLow,
    TxBitHigh,
    TxAck,
}

#[derive(Debug, Clone, Default)]
struct Channel {
    /// To the C64.
    out: Vec<u8>,
    pos: usize,
    /// From the C64, written to disk on close.
    write: Option<(Vec<u8>, FileType, Vec<u8>)>,
}

#[derive(Debug, Clone)]
pub struct Drive {
    pub device: u8,
    disk: Option<Disk>,
    state: State,
    /// When the state began.
    since: u64,
    now: u64,
    pull: Pulls,
    atn: bool,
    listening: bool,
    talking: bool,
    secondary: u8,
    /// Bytes to the drive are a file name for this channel.
    opening: Option<u8>,
    name: Vec<u8>,
    shift: u8,
    bits: u8,
    eoi: bool,
    channels: [Channel; 16],
    status: Vec<u8>,
    status_pos: usize,
    error: bool,
    command: Vec<u8>,
    self_test_until: u64,
    /// The motor runs until then; data is ready from `ready_at`.
    motor_until: u64,
    ready_at: u64,
}

impl Drive {
    /// Plugged in and thereby switched on.
    pub fn new(disk: Option<Disk>) -> Drive {
        let mut d = Drive {
            device: 8,
            disk,
            state: State::Idle,
            since: 0,
            now: 0,
            pull: Pulls::default(),
            atn: false,
            listening: false,
            talking: false,
            secondary: 0,
            opening: None,
            name: Vec::new(),
            shift: 0,
            bits: 0,
            eoi: false,
            channels: Default::default(),
            status: Vec::new(),
            status_pos: 0,
            error: false,
            command: Vec::new(),
            self_test_until: SELF_TEST,
            motor_until: SELF_TEST,
            ready_at: 0,
        };
        d.set_status(73, "REPR-COMDR DRIVE", 0, 0);
        d.error = false; // the power-on message is no error
        d
    }

    /// The reset line: files are gone, the self test runs again.
    pub fn reset(&mut self) {
        *self = Drive::new(self.disk.take());
    }

    pub fn disk(&self) -> Option<&Disk> {
        self.disk.as_ref()
    }

    /// Change the disk (or take it out); open files are lost.
    pub fn insert(&mut self, disk: Option<Disk>) {
        self.disk = disk;
        self.channels = Default::default();
    }

    /// The drive light: on in the self test and while a file is open,
    /// blinking after an error until the status is read.
    pub fn light(&self) -> bool {
        if self.now < self.self_test_until {
            return true;
        }
        if self.error {
            return (self.now / BLINK) % 2 == 0;
        }
        self.channels
            .iter()
            .take(15)
            .any(|c| c.write.is_some() || c.pos < c.out.len())
    }

    pub fn motor(&self) -> bool {
        self.now < self.motor_until
    }

    pub fn pulls(&self) -> Pulls {
        self.pull
    }

    /// What the drive says on channel 15, without reading it.
    pub fn status_text(&self) -> String {
        String::from_utf8_lossy(&self.status).trim_end().to_string()
    }

    fn go(&mut self, s: State) {
        self.state = s;
        self.since = self.now;
    }

    /// `cycles` pass with the lines as the C64 pulls them. Call often enough
    /// (every instruction) while the bus is busy.
    pub fn step(&mut self, cycles: u64, c64: Pulls) {
        self.now += cycles;
        if self.now < self.self_test_until {
            // Still starting up, but the hardware already answers ATN.
            self.pull = Pulls {
                data: c64.atn,
                ..Pulls::default()
            };
            self.atn = false;
            return;
        }
        if c64.atn != self.atn {
            self.atn = c64.atn;
            if c64.atn {
                self.attention();
            } else {
                self.attention_over();
            }
        }
        // Several steps may be due at once.
        for _ in 0..4 {
            let was = self.state;
            self.advance(c64);
            if self.state == was {
                break;
            }
        }
    }

    fn attention(&mut self) {
        self.pull = Pulls {
            data: true,
            ..Pulls::default()
        };
        self.go(State::AtnStart);
    }

    fn attention_over(&mut self) {
        if self.talking {
            self.go(State::Turnaround);
        } else if !self.listening {
            self.pull = Pulls::default();
            self.go(State::Idle);
        }
    }

    fn advance(&mut self, c64: Pulls) {
        let waited = self.now - self.since;
        match self.state {
            State::Idle => {}
            State::AtnStart => {
                // After the self test the C64 may be waiting for us already,
                // past the point where it took CLK.
                if c64.clk || waited > 500 {
                    self.go(State::RxHold);
                }
            }
            State::RxHold => {
                if !c64.clk {
                    self.pull.data = false;
                    self.eoi = false;
                    self.go(State::RxReady);
                }
            }
            State::RxReady => {
                if c64.clk {
                    self.bits = 0;
                    self.go(State::RxBit);
                } else if waited > EOI_WAIT && !self.eoi && !self.atn {
                    self.eoi = true;
                    self.pull.data = true;
                    self.go(State::RxEoiAck);
                }
            }
            State::RxEoiAck => {
                if waited >= EOI_ACK {
                    self.pull.data = false;
                    self.go(State::RxReady);
                }
            }
            State::RxBit => {
                if !c64.clk {
                    self.shift = (self.shift >> 1) | if c64.data { 0 } else { 0x80 };
                    self.go(State::RxBitDone);
                }
            }
            State::RxBitDone => {
                if c64.clk {
                    self.bits += 1;
                    if self.bits < 8 {
                        self.go(State::RxBit);
                        return;
                    }
                    self.pull.data = true;
                    self.go(State::RxHold);
                    if self.atn {
                        self.bus_command(self.shift);
                    } else {
                        self.receive(self.shift);
                    }
                }
            }
            State::Turnaround => {
                if !c64.clk && waited >= 20 {
                    self.pull = Pulls {
                        clk: true,
                        ..Pulls::default()
                    };
                    self.go(State::TxGap);
                }
            }
            State::TxGap => {
                if waited < TURNAROUND || self.now < self.ready_at {
                    return;
                }
                self.pull = Pulls::default();
                match self.peek() {
                    // Nothing to send: silence tells the C64 so.
                    None => self.go(State::Idle),
                    Some((byte, last)) => {
                        self.shift = byte;
                        self.eoi = last;
                        self.go(State::TxWaitListener);
                    }
                }
            }
            State::TxWaitListener => {
                if !c64.data {
                    self.go(if self.eoi {
                        State::TxEoiLow
                    } else {
                        State::TxStart
                    });
                }
            }
            State::TxEoiLow => {
                if c64.data {
                    self.go(State::TxEoiHigh);
                }
            }
            State::TxEoiHigh => {
                if !c64.data {
                    self.go(State::TxStart);
                }
            }
            State::TxStart => {
                if waited >= 40 {
                    self.bits = 0;
                    self.put_bit();
                }
            }
            State::TxBitLow => {
                if waited >= BIT {
                    self.pull.clk = false;
                    self.go(State::TxBitHigh);
                }
            }
            State::TxBitHigh => {
                if waited >= BIT {
                    self.bits += 1;
                    if self.bits < 8 {
                        self.put_bit();
                    } else {
                        self.pull = Pulls {
                            clk: true,
                            ..Pulls::default()
                        };
                        self.go(State::TxAck);
                    }
                }
            }
            State::TxAck => {
                if c64.data {
                    self.sent();
                    self.go(State::TxGap);
                }
            }
        }
    }

    fn put_bit(&mut self) {
        self.pull.clk = true;
        self.pull.data = self.shift & (1 << self.bits) == 0;
        self.go(State::TxBitLow);
    }

    /// A byte under ATN: who listens, who talks, on which channel.
    fn bus_command(&mut self, b: u8) {
        match b {
            0x3F => {
                self.end_of_data();
                self.listening = false;
            }
            0x5F => self.talking = false,
            0x20..=0x3E => {
                self.listening = b & 0x1F == self.device;
                self.talking &= !self.listening;
            }
            0x40..=0x5E => {
                self.talking = b & 0x1F == self.device;
                self.listening &= !self.talking;
            }
            _ if !(self.listening || self.talking) => {}
            _ => {
                self.secondary = b & 0x0F;
                match b & 0xF0 {
                    0xF0 => {
                        self.opening = Some(self.secondary);
                        self.name.clear();
                    }
                    0xE0 => self.close(self.secondary),
                    _ => {}
                }
            }
        }
    }

    fn receive(&mut self, b: u8) {
        if self.opening.is_some() {
            if self.name.len() < 256 {
                self.name.push(b);
            }
        } else if self.secondary == 15 {
            self.command.push(b);
        } else if let Some((_, _, data)) = &mut self.channels[self.secondary as usize].write {
            data.push(b);
            self.spin();
        }
    }

    /// UNLISTEN: a name or a command is complete.
    fn end_of_data(&mut self) {
        if let Some(ch) = self.opening.take() {
            let name = std::mem::take(&mut self.name);
            if ch == 15 {
                self.command = name;
            } else {
                self.open(ch, &name);
            }
        }
        if !self.command.is_empty() {
            let c = std::mem::take(&mut self.command);
            self.execute(&c);
        }
    }

    /// The next byte for the C64 and whether it is the last.
    fn peek(&self) -> Option<(u8, bool)> {
        let (data, pos) = if self.secondary == 15 {
            (&self.status, self.status_pos)
        } else {
            let c = &self.channels[self.secondary as usize];
            (&c.out, c.pos)
        };
        data.get(pos).map(|b| (*b, pos + 1 == data.len()))
    }

    fn sent(&mut self) {
        if self.secondary == 15 {
            self.status_pos += 1;
            if self.status_pos == self.status.len() {
                self.set_status(0, " OK", 0, 0);
            }
        } else {
            self.channels[self.secondary as usize].pos += 1;
            self.motor_until = self.now + SPIN_DOWN;
        }
    }

    fn set_status(&mut self, code: u8, text: &str, track: u8, sector: u8) {
        self.status = format!("{code:02},{text},{track:02},{sector:02}\r").into_bytes();
        self.status_pos = 0;
        self.error = code >= 20;
    }

    /// The disk has to turn before anything can be read.
    fn spin(&mut self) {
        if !self.motor() {
            self.ready_at = self.now + SPIN_UP;
        }
        self.motor_until = self.now + SPIN_DOWN;
    }

    fn open(&mut self, ch: u8, name: &[u8]) {
        self.channels[ch as usize] = Channel::default();
        self.set_status(0, " OK", 0, 0);
        self.spin();
        let Some(disk) = &mut self.disk else {
            self.set_status(74, "DRIVE NOT READY", 0, 0);
            return;
        };
        if name.first() == Some(&b'$') {
            self.channels[ch as usize].out = disk.listing();
            return;
        }
        // [@][0:]NAME[,TYPE][,MODE]
        let mut parts = name.split(|c| *c == b',');
        let mut file = parts.next().unwrap_or_default();
        let replace = file.first() == Some(&b'@');
        if let Some(i) = file.iter().position(|c| *c == b':') {
            file = &file[i + 1..];
        }
        let mut kind = (ch < 2).then_some(FileType::Prg);
        let mut write = ch == 1;
        for p in parts {
            match p.first() {
                Some(b'P') => kind = Some(FileType::Prg),
                Some(b'S') => kind = Some(FileType::Seq),
                Some(b'U') => kind = Some(FileType::Usr),
                Some(b'W') => write = true,
                Some(b'R') => write = false,
                _ => {}
            }
        }
        if file.is_empty() {
            self.set_status(34, "SYNTAX ERROR", 0, 0);
        } else if write {
            if file.iter().any(|c| matches!(c, b'*' | b'?')) {
                self.set_status(33, "SYNTAX ERROR", 0, 0);
                return;
            }
            let file = &file[..file.len().min(16)];
            if disk.find(file).is_some() {
                if !replace {
                    self.set_status(63, "FILE EXISTS", 0, 0);
                    return;
                }
                disk.scratch(file);
            }
            self.channels[ch as usize].write =
                Some((file.to_vec(), kind.unwrap_or(FileType::Seq), Vec::new()));
        } else {
            match disk.find(file) {
                Some(e) => self.channels[ch as usize].out = disk.read(&e),
                None => self.set_status(62, "FILE NOT FOUND", 0, 0),
            }
        }
    }

    fn close(&mut self, ch: u8) {
        if ch == 15 {
            // Closing the command channel closes every file.
            for c in 0..15 {
                self.close(c);
            }
            return;
        }
        let c = std::mem::take(&mut self.channels[ch as usize]);
        if let (Some((name, kind, data)), Some(disk)) = (c.write, &mut self.disk) {
            match disk.write(&name, kind, &data) {
                Ok(()) => {}
                Err(DiskError::Full) => self.set_status(72, "DISK FULL", 0, 0),
                Err(DiskError::Exists) => self.set_status(63, "FILE EXISTS", 0, 0),
            }
        }
    }

    fn execute(&mut self, command: &[u8]) {
        let end = command.iter().rposition(|c| *c != 13).map_or(0, |i| i + 1);
        let command = &command[..end];
        let Some(first) = command.first() else { return };
        let arg = command
            .iter()
            .position(|c| *c == b':')
            .map_or(&[][..], |i| &command[i + 1..]);
        self.set_status(0, " OK", 0, 0);
        self.spin();
        let Some(disk) = &mut self.disk else {
            self.set_status(74, "DRIVE NOT READY", 0, 0);
            return;
        };
        match first {
            b'I' | b'V' => {}
            b'S' if !arg.is_empty() => {
                let gone = disk.scratch(arg);
                self.set_status(1, "FILES SCRATCHED", gone.min(99) as u8, 0);
            }
            b'R' => {
                let mut names = arg.splitn(2, |c| *c == b'=');
                let new = names.next().unwrap_or_default().to_vec();
                let old = names.next().unwrap_or_default();
                if new.is_empty() || old.is_empty() {
                    self.set_status(34, "SYNTAX ERROR", 0, 0);
                } else if disk.find(&new).is_some() {
                    self.set_status(63, "FILE EXISTS", 0, 0);
                } else if let Some(e) = disk.find(old) {
                    disk.rename(&e, &new);
                } else {
                    self.set_status(62, "FILE NOT FOUND", 0, 0);
                }
            }
            b'N' if !arg.is_empty() => {
                let text = String::from_utf8_lossy(arg).to_string();
                let (name, id) = text.split_once(',').unwrap_or((&text, "RC"));
                *disk = Disk::blank(name, id);
            }
            b'U' => self.set_status(73, "REPR-COMDR DRIVE", 0, 0),
            _ => self.set_status(31, "SYNTAX ERROR", 0, 0),
        }
        if first == &b'U' {
            self.error = false;
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::firmware::{Firmware, assemble_builtin};
    use crate::machine::{Machine, Wiring};
    use std::sync::Arc;

    /// A serial bus master with the KERNAL's documented timing, written for
    /// this test: runs `script` at power-on and leaves its results in RAM.
    /// $02 = error bits (1 device not present, 2 no handshake), $03 = 1 when
    /// done, $04/$05 = end of the received data.
    fn master(script: &str) -> Arc<Firmware> {
        let src = format!(
            "
PORT = $DD00
        * = $E000
reset:  sei
        ldx #$FF
        txs
        lda #0
        sta $02
        sta $03
        lda #$07
        sta PORT
        lda #$3F
        sta $DD02
        ldx #20                 ; still inside the drive's self test
@w1:    ldy #0
@w2:    lda #20
@w3:    sec
        sbc #1
        bne @w3
        dey
        bne @w2
        dex
        bne @w1
{script}
        inc $03
halt:   jmp halt

; lines: ATN $08, CLK $10, DATA $20 (1 = pull low); in: CLK $40, DATA $80
atnon:  lda PORT
        ora #$08
        sta PORT
        lda PORT                ; take CLK, let DATA go
        ora #$10
        and #$DF
        sta PORT
        ldx #200                ; 1 ms
@l:     dex
        bne @l
        rts
atnoff: lda PORT
        and #$F7
        sta PORT
        rts
release: lda PORT
        and #$C7
        sta PORT
        ldx #10
@l:     dex
        bne @l
        rts

; send A; carry set = last byte
send:   sta $10
        ror $11
        lda PORT
        and #$DF
        sta PORT
        lda PORT                ; nobody holds DATA?
        bmi @none
        lda PORT                ; ready to send
        and #$EF
        sta PORT
        bit $11
        bpl @noeoi
@e1:    bit PORT
        bpl @e1
@e2:    bit PORT
        bmi @e2
@noeoi: bit PORT
        bpl @noeoi
        lda PORT
        ora #$10
        sta PORT
        ldy #8
@bit:   lsr $10
        lda PORT
        and #$DF
        bcs @one
        ora #$20
@one:   sta PORT
        nop
        nop
        and #$EF                ; CLK high: valid
        sta PORT
        nop
        nop
        nop
        nop
        lda PORT
        and #$DF
        ora #$10
        sta PORT
        dey
        bne @bit
        ldx #100                ; accepted within 1 ms?
@ack:   bit PORT
        bpl @ok
        dex
        bne @ack
        lda #2
        .byte $2C
@none:  lda #1
        ora $02
        sta $02
@ok:    rts

; send the name at name, ended by 0
sendname: ldx #0
@l:     stx $12
        lda name+1,x
        cmp #1                  ; carry clear at the end
        lda #0
        rol
        eor #1
        lsr                     ; carry = last
        lda name,x
        jsr send
        ldx $12
        inx
        lda name,x
        bne @l
        rts

; after TALK: hand the bus over
turn:   lda PORT
        ora #$20
        sta PORT
        lda PORT
        and #$F7
        sta PORT
        lda PORT
        and #$EF
        sta PORT
@w:     bit PORT
        bvs @w
        rts

; receive until EOI to ($04)
recv:   lda #0
        sta $13
@byte:  lda PORT
        and #$EF
        sta PORT
@rdy:   bit PORT                ; talker ready
        bvc @rdy
        lda PORT
        and #$DF
        sta PORT
        ldx #28                 ; ~256 cycles
@first: bit PORT
        bvc @bits
        dex
        bne @first
        lda $13
        bne @fail               ; twice: nothing to send
        inc $13
        lda PORT
        ora #$20
        sta PORT
        ldx #12
@p:     dex
        bne @p
        lda PORT
        and #$DF
        sta PORT
        ldx #28
        bne @first
@fail:  lda #2
        ora $02
        sta $02
        rts
@bits:  ldy #8
@hi:    lda PORT
        cmp PORT
        bne @hi
        asl
        bpl @hi
        ror $10
@lo:    bit PORT
        bvs @lo
        dey
        bne @hi
        lda PORT
        ora #$20
        sta PORT
        ldy #0
        lda $10
        sta ($04),y
        inc $04
        bne @n
        inc $05
@n:     lda $13
        beq @byte
        rts
        * = $FFFA
        .word reset, reset, reset
"
        );
        let kernal = assemble_builtin("master", &src).window(0xE000, 0x2000);
        let mut basic = [0u8; 0x2000];
        basic[1] = 0xA0; // a start vector, never used
        Arc::new(Firmware::from_images(&basic, &kernal, &[]).unwrap())
    }

    /// OPEN `ch` with a name, then read it all to $0800.
    fn load(name: &str, ch: u8) -> String {
        format!(
            "
        lda #0
        sta $04
        lda #8
        sta $05
        jsr atnon
        lda #$28
        clc
        jsr send
        lda #$F0+{ch}
        clc
        jsr send
        jsr atnoff
        jsr sendname
        jsr atnon
        lda #$3F
        clc
        jsr send
        jsr atnoff
        jsr release
{}
        jmp over
name:   .byte \"{name}\", 0, 0
over:
",
            talk(ch)
        )
    }

    fn talk(ch: u8) -> String {
        format!(
            "
        jsr atnon
        lda #$48
        clc
        jsr send
        lda #$60+{ch}
        clc
        jsr send
        jsr turn
        jsr recv
        jsr atnon
        lda #$5F
        clc
        jsr send
        jsr atnoff
        jsr release
"
        )
    }

    fn disk() -> Disk {
        let mut d = Disk::blank("TEST", "RC");
        let long: Vec<u8> = (0..1000u32).map(|i| (i * 7 % 251) as u8).collect();
        d.write(b"LONG", FileType::Prg, &long).unwrap();
        d.write(b"ONE", FileType::Prg, &[0x5A]).unwrap();
        d
    }

    fn run(script: &str, wiring: Wiring, drive: Option<Drive>) -> (Machine, Vec<u8>) {
        let mut m = Machine::with_firmware(wiring, None, master(script));
        *m.drive_mut() = drive;
        for _ in 0..600 {
            m.run_frames(1);
            if m.ram(3) != 0 {
                break;
            }
        }
        let end = u16::from(m.ram(4)) | (u16::from(m.ram(5)) << 8);
        let data = (0x0800..end.max(0x0800)).map(|a| m.ram(a)).collect();
        (m, data)
    }

    #[test]
    fn a_file_loads_over_the_wires() {
        let d = disk();
        let want = d.read(&d.find(b"LONG").unwrap());
        for (name, want) in [("LO*", want), ("0:ONE", vec![0x5A]), ("$", d.listing())] {
            let (m, got) = run(
                &load(name, 0),
                Wiring::healthy(),
                Some(Drive::new(Some(disk()))),
            );
            assert_eq!((m.ram(2), m.ram(3)), (0, 1), "{name}");
            assert_eq!(got, want, "{name}");
        }
    }

    #[test]
    fn a_missing_file_blinks_until_the_status_is_read() {
        let missing = load("NIX", 0);
        let (m, got) = run(&missing, Wiring::healthy(), Some(Drive::new(Some(disk()))));
        assert_eq!((m.ram(2), got.len()), (2, 0), "silence instead of data");
        assert_eq!(m.drive().unwrap().status_text(), "62,FILE NOT FOUND,00,00");
        assert!(m.drive().unwrap().error);
        let (m, got) = run(
            &(missing + &talk(15)),
            Wiring::healthy(),
            Some(Drive::new(Some(disk()))),
        );
        assert_eq!(got, b"62,FILE NOT FOUND,00,00\r");
        assert!(!m.drive().unwrap().error);
    }

    #[test]
    fn a_file_saves_over_the_wires() {
        let script = "
        jsr atnon
        lda #$28
        clc
        jsr send
        lda #$F1
        clc
        jsr send
        jsr atnoff
        jsr sendname
        jsr atnon
        lda #$3F
        clc
        jsr send
        jsr atnon
        lda #$28
        clc
        jsr send
        lda #$61
        clc
        jsr send
        jsr atnoff
        lda #$01
        clc
        jsr send
        lda #$08
        clc
        jsr send
        lda #$EE
        sec
        jsr send
        jsr atnon
        lda #$3F
        clc
        jsr send
        jsr atnon
        lda #$28
        clc
        jsr send
        lda #$E1
        clc
        jsr send
        lda #$3F
        clc
        jsr send
        jsr atnoff
        jsr release
        jmp over
name:   .byte \"MINE\", 0, 0
over:
";
        let (m, _) = run(script, Wiring::healthy(), Some(Drive::new(Some(disk()))));
        assert_eq!((m.ram(2), m.ram(3)), (0, 1));
        let d = m.drive().unwrap().disk().unwrap();
        let e = d.find(b"MINE").expect("saved");
        assert_eq!(d.read(&e), [0x01, 0x08, 0xEE]);
    }

    #[test]
    fn nobody_answers_without_a_drive_or_drivers() {
        let only_listen = "
        jsr atnon
        lda #$28
        clc
        jsr send
        jsr atnoff
        jmp over
name:   .byte 0, 0
over:
";
        let (m, _) = run(only_listen, Wiring::healthy(), None);
        assert_eq!((m.ram(2), m.ram(3)), (1, 1), "device not present");
        let dead = Wiring {
            serial: false,
            ..Wiring::healthy()
        };
        let (m, _) = run(only_listen, dead, Some(Drive::new(None)));
        assert_eq!((m.ram(2), m.ram(3)), (1, 1), "dead 7406");
        let (m, _) = run(only_listen, Wiring::healthy(), Some(Drive::new(None)));
        assert_eq!((m.ram(2), m.ram(3)), (0, 1), "present even with no disk");
    }
}
