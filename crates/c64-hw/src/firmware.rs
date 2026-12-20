//! Our own firmware for the board's ROM sockets and the diagnostic cartridge.
//!
//! No Commodore ROM images ship with the game. U4 (BASIC+KERNAL) and U5
//! (characters) hold our own MIT replacements built from `rom/*.s` with our
//! assembler ([`crate::asm`]) the first time they are needed.

use std::sync::OnceLock;

use crate::asm;

pub const KERNAL_SOURCE: &str = include_str!("../rom/kernal.s");
pub const DIAG_SOURCE: &str = include_str!("../rom/diag.s");
pub const SIDTEST_SOURCE: &str = include_str!("../rom/sidtest.s");
pub const FONT: &str = include_str!("../rom/font.s");
pub const FONT_LOWER: &str = include_str!("../rom/font_lower.s");
pub const FONT_GFX: &str = include_str!("../rom/font_gfx.s");

/// Contents of the board ROMs.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Firmware {
    /// $A000-$BFFF (first half of U4).
    pub basic: Vec<u8>,
    /// $E000-$FFFF (second half of U4).
    pub kernal: Vec<u8>,
    /// 4 KB character ROM (U5): upper case set, reversed, lower case set,
    /// reversed; 8 bytes per character.
    pub chargen: Vec<u8>,
}

fn includes(name: &str) -> Option<String> {
    match name {
        "font.s" => Some(FONT.to_string()),
        "font_lower.s" => Some(FONT_LOWER.to_string()),
        "font_gfx.s" => Some(FONT_GFX.to_string()),
        _ => None,
    }
}

/// Assemble a built-in source; built-in sources are tested, so a failure is
/// a bug in the repository.
pub fn assemble_builtin(name: &str, src: &str) -> asm::Image {
    asm::assemble(name, src, &includes)
        .unwrap_or_else(|e| panic!("built-in ROM source does not assemble: {e}"))
}

impl Firmware {
    /// The open firmware, assembled once per process.
    pub fn open() -> &'static Firmware {
        static FW: OnceLock<Firmware> = OnceLock::new();
        FW.get_or_init(|| {
            let kernal = assemble_builtin("kernal.s", KERNAL_SOURCE).window(0xE000, 0x2000);
            let mut basic = vec![0xFF; 0x2000];
            let sig = b"REPR-COMDR OPEN ROM (MIT): NO BASIC YET";
            basic[..sig.len()].copy_from_slice(sig);
            Firmware {
                basic,
                kernal,
                chargen: chargen(),
            }
        })
    }
}

/// Character ROM: our font (codes 0-63) and graphics (64-127) form the upper
/// case set; the lower case set puts a-z at 1-26 and A-Z at 65-90. Codes
/// 128-255 of each set are the reversed glyphs, like on the real chip.
fn chargen() -> Vec<u8> {
    let glyphs = |src: &str, count: usize| {
        let img = assemble_builtin("chargen", &format!("* = 0\n{src}"));
        assert_eq!(img.bytes.len(), count * 8, "glyph count");
        img.bytes
    };
    let font = glyphs(".include \"font.s\"", 64);
    let gfx = glyphs(".include \"font_gfx.s\"", 64);
    let lower = glyphs(".include \"font_lower.s\"", 26);

    let mut upper = [font.clone(), gfx.clone()].concat();
    let mut lower_set = upper.clone();
    lower_set[8..8 + 26 * 8].copy_from_slice(&lower);
    lower_set[(64 + 1) * 8..(64 + 27) * 8].copy_from_slice(&font[8..27 * 8]);

    let mut rom = Vec::with_capacity(4096);
    for set in [&mut upper, &mut lower_set] {
        rom.extend_from_slice(set);
        rom.extend(set.iter().map(|b| !b));
    }
    rom
}

/// Our diagnostic cartridge ROMH image (8 KB at $E000), assembled once.
pub fn diag_romh() -> &'static [u8] {
    static ROM: OnceLock<Vec<u8>> = OnceLock::new();
    ROM.get_or_init(|| assemble_builtin("diag.s", DIAG_SOURCE).window(0xE000, 0x2000))
}

/// Our SID test cartridge ROMH image (8 KB at $E000), assembled once.
pub fn sidtest_romh() -> &'static [u8] {
    static ROM: OnceLock<Vec<u8>> = OnceLock::new();
    ROM.get_or_init(|| assemble_builtin("sidtest.s", SIDTEST_SOURCE).window(0xE000, 0x2000))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn open_firmware_layout() {
        let fw = Firmware::open();
        assert_eq!(fw.basic.len(), 0x2000);
        assert_eq!(fw.kernal.len(), 0x2000);
        assert_eq!(fw.chargen.len(), 0x1000);
        let reset = u16::from_le_bytes([fw.kernal[0x1FFC], fw.kernal[0x1FFD]]);
        assert_eq!(reset, 0xE000);
        // 'A' upper case, its reverse, and lower case 'a' differ.
        let a = &fw.chargen[8..16];
        assert!(a.iter().any(|b| *b != 0));
        assert!(
            fw.chargen[0x408..0x410]
                .iter()
                .zip(a)
                .all(|(r, n)| *r == !n)
        );
        assert_ne!(&fw.chargen[0x808..0x810], a);
        // Lower case set: shifted A (65) is the upper case A.
        assert_eq!(&fw.chargen[0x800 + 65 * 8..0x800 + 66 * 8], a);
        // Reverse space is a solid block (the cursor).
        assert!(
            fw.chargen[0x400 + 32 * 8..0x400 + 33 * 8]
                .iter()
                .all(|b| *b == 0xFF)
        );
    }
}
