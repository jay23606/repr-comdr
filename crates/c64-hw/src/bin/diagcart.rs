//! Write the repr-comdr diagnostic cartridge (or, with `--sid`, the SID test
//! cartridge) to a file, to run it on a real C64 (C64 Ultimate, EasyFlash in
//! Ultimax mode, EPROM) or in an emulator.
//!
//!     cargo run -p c64-hw --bin diagcart -- diag.crt          # .crt image
//!     cargo run -p c64-hw --bin diagcart -- diag.bin          # raw 8 KB for an EPROM
//!     cargo run -p c64-hw --bin diagcart -- --sid sidtest.crt # SID test cartridge

use c64_hw::machine::Cartridge;

fn main() {
    let mut args: Vec<String> = std::env::args().skip(1).collect();
    let sid = args.first().is_some_and(|a| a == "--sid");
    if sid {
        args.remove(0);
    }
    let Some(path) = args.first().cloned() else {
        eprintln!("usage: diagcart [--sid] <out.crt|out.bin>");
        std::process::exit(2);
    };
    let cart = if sid {
        Cartridge::sid_test()
    } else {
        Cartridge::diagnostic()
    };
    let bytes = if path.to_ascii_lowercase().ends_with(".bin") {
        cart.romh.clone()
    } else {
        cart.to_crt()
    };
    if let Err(e) = std::fs::write(&path, &bytes) {
        eprintln!("cannot write {path}: {e}");
        std::process::exit(1);
    }
    println!("{path}: {} bytes ({})", bytes.len(), cart.name);
}
