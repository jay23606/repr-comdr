//! A small two-pass 6502 assembler (our own, MIT).
//!
//! Enough to build the diagnostic cartridge ROM from readable source without
//! a third-party toolchain. Syntax (close to ca65/64tass):
//!
//! ```text
//! ; comment
//! SCREEN = $0400          ; constant
//!         .org $E000      ; or: * = $E000
//! reset:  sei             ; global label
//! @loop:  lda table,x     ; local label, scoped to the last global label
//!         bne @loop
//!         .byte 1, $02, %11, 'A', "raw ascii"
//!         .word reset
//!         .scr "SCREEN CODES"
//!         .fill 16, $EA   ; 16 bytes of $EA
//!         .include "font.s"
//! ```
//!
//! Numbers: `$hex`, `%binary`, decimal, `'c'`. Operators: unary `<` (low
//! byte), `>` (high byte), `-`, `~`; binary `* / + - << >> & ^ |` with the
//! usual precedence; `[ ]` groups (parentheses mean indirect addressing);
//! `*` alone is the current address. Only documented NMOS opcodes.
//!
//! Zero page addressing is chosen when the operand's value is known in the
//! first pass and fits in a byte; forward references use absolute mode.

use std::collections::HashMap;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct AsmError {
    pub file: String,
    pub line: usize,
    pub msg: String,
}

impl std::fmt::Display for AsmError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "{}:{}: {}", self.file, self.line, self.msg)
    }
}

impl std::error::Error for AsmError {}

/// Assembled image: `bytes[0]` lives at `origin`. Gaps are filled with `$FF`
/// (erased EPROM).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Image {
    pub origin: u16,
    pub bytes: Vec<u8>,
    pub symbols: HashMap<String, i64>,
}

impl Image {
    /// The image placed in a window `[start, start + len)`, padded with $FF.
    pub fn window(&self, start: u16, len: usize) -> Vec<u8> {
        let mut out = vec![0xFF; len];
        for (i, b) in self.bytes.iter().enumerate() {
            let addr = self.origin as usize + i;
            if addr >= start as usize && addr < start as usize + len {
                out[addr - start as usize] = *b;
            }
        }
        out
    }

    pub fn symbol(&self, name: &str) -> Option<i64> {
        self.symbols.get(name).copied()
    }
}

/// Assemble `main` (named `main_name`); `.include "x"` is resolved by `files`.
pub fn assemble(
    main_name: &str,
    main: &str,
    files: &dyn Fn(&str) -> Option<String>,
) -> Result<Image, AsmError> {
    let mut lines = Vec::new();
    load(main_name, main, files, &mut lines, 0)?;
    let mut asm = Asm::default();
    asm.pass(&lines, false)?;
    asm.pass(&lines, true)?;
    asm.finish()
}

#[derive(Debug, Clone)]
struct Line {
    file: String,
    no: usize,
    text: String,
}

fn load(
    name: &str,
    src: &str,
    files: &dyn Fn(&str) -> Option<String>,
    out: &mut Vec<Line>,
    depth: usize,
) -> Result<(), AsmError> {
    for (i, raw) in src.lines().enumerate() {
        let text = strip_comment(raw).trim().to_string();
        let err = |msg: String| AsmError {
            file: name.to_string(),
            line: i + 1,
            msg,
        };
        if let Some(rest) = text.strip_prefix(".include") {
            let inc = rest.trim().trim_matches('"');
            if depth > 8 {
                return Err(err("includes nested too deep".into()));
            }
            let body = files(inc).ok_or_else(|| err(format!("cannot include {inc:?}")))?;
            load(inc, &body, files, out, depth + 1)?;
            continue;
        }
        out.push(Line {
            file: name.to_string(),
            no: i + 1,
            text,
        });
    }
    Ok(())
}

fn strip_comment(s: &str) -> &str {
    let mut in_str = None;
    for (i, c) in s.char_indices() {
        match (c, in_str) {
            ('"' | '\'', None) => in_str = Some(c),
            (q, Some(open)) if q == open => in_str = None,
            (';', None) => return &s[..i],
            _ => {}
        }
    }
    s
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Mode {
    Imp,
    Acc,
    Imm,
    Zp,
    ZpX,
    ZpY,
    Abs,
    AbsX,
    AbsY,
    Ind,
    IndX,
    IndY,
    Rel,
}

impl Mode {
    fn operand_len(self) -> u16 {
        match self {
            Mode::Imp | Mode::Acc => 0,
            Mode::Abs | Mode::AbsX | Mode::AbsY | Mode::Ind => 2,
            _ => 1,
        }
    }
}

/// Opcode for a mnemonic in an addressing mode.
fn opcode(mn: &str, mode: Mode) -> Option<u8> {
    use Mode::*;
    // Group-one ALU ops share a layout: imm, zp, zpx, abs, absx, absy, indx, indy.
    let alu = |base: u8| -> Option<u8> {
        Some(match mode {
            Imm => base + 0x08,
            Zp => base + 0x04,
            ZpX => base + 0x14,
            Abs => base + 0x0C,
            AbsX => base + 0x1C,
            AbsY => base + 0x18,
            IndX => base,
            IndY => base + 0x10,
            _ => return None,
        })
    };
    // Shifts/rotates: acc, zp, zpx, abs, absx.
    let shift = |base: u8| -> Option<u8> {
        Some(match mode {
            Acc | Imp => base + 0x0A,
            Zp => base + 0x06,
            ZpX => base + 0x16,
            Abs => base + 0x0E,
            AbsX => base + 0x1E,
            _ => return None,
        })
    };
    let implied = |op: u8| (mode == Imp).then_some(op);
    let branch = |op: u8| (mode == Rel).then_some(op);
    match mn {
        "ORA" => alu(0x01),
        "AND" => alu(0x21),
        "EOR" => alu(0x41),
        "ADC" => alu(0x61),
        "LDA" => alu(0xA1),
        "CMP" => alu(0xC1),
        "SBC" => alu(0xE1),
        "STA" => {
            if mode == Imm {
                None
            } else {
                alu(0x81)
            }
        }
        "ASL" => shift(0x00),
        "ROL" => shift(0x20),
        "LSR" => shift(0x40),
        "ROR" => shift(0x60),
        "INC" | "DEC" => {
            let base = if mn == "INC" { 0xE0 } else { 0xC0 };
            match mode {
                Zp => Some(base + 0x06),
                ZpX => Some(base + 0x16),
                Abs => Some(base + 0x0E),
                AbsX => Some(base + 0x1E),
                _ => None,
            }
        }
        "LDX" => match mode {
            Imm => Some(0xA2),
            Zp => Some(0xA6),
            ZpY => Some(0xB6),
            Abs => Some(0xAE),
            AbsY => Some(0xBE),
            _ => None,
        },
        "LDY" => match mode {
            Imm => Some(0xA0),
            Zp => Some(0xA4),
            ZpX => Some(0xB4),
            Abs => Some(0xAC),
            AbsX => Some(0xBC),
            _ => None,
        },
        "STX" => match mode {
            Zp => Some(0x86),
            ZpY => Some(0x96),
            Abs => Some(0x8E),
            _ => None,
        },
        "STY" => match mode {
            Zp => Some(0x84),
            ZpX => Some(0x94),
            Abs => Some(0x8C),
            _ => None,
        },
        "CPX" | "CPY" => {
            let base = if mn == "CPX" { 0xE0 } else { 0xC0 };
            match mode {
                Imm => Some(base),
                Zp => Some(base + 0x04),
                Abs => Some(base + 0x0C),
                _ => None,
            }
        }
        "BIT" => match mode {
            Zp => Some(0x24),
            Abs => Some(0x2C),
            _ => None,
        },
        "JMP" => match mode {
            Abs => Some(0x4C),
            Ind => Some(0x6C),
            _ => None,
        },
        "JSR" => (mode == Abs).then_some(0x20),
        "BPL" => branch(0x10),
        "BMI" => branch(0x30),
        "BVC" => branch(0x50),
        "BVS" => branch(0x70),
        "BCC" => branch(0x90),
        "BCS" => branch(0xB0),
        "BNE" => branch(0xD0),
        "BEQ" => branch(0xF0),
        "BRK" => implied(0x00),
        "PHP" => implied(0x08),
        "CLC" => implied(0x18),
        "PLP" => implied(0x28),
        "SEC" => implied(0x38),
        "RTI" => implied(0x40),
        "PHA" => implied(0x48),
        "CLI" => implied(0x58),
        "RTS" => implied(0x60),
        "PLA" => implied(0x68),
        "SEI" => implied(0x78),
        "DEY" => implied(0x88),
        "TXA" => implied(0x8A),
        "TYA" => implied(0x98),
        "TXS" => implied(0x9A),
        "TAY" => implied(0xA8),
        "TAX" => implied(0xAA),
        "CLV" => implied(0xB8),
        "TSX" => implied(0xBA),
        "INY" => implied(0xC8),
        "DEX" => implied(0xCA),
        "CLD" => implied(0xD8),
        "INX" => implied(0xE8),
        "NOP" => implied(0xEA),
        "SED" => implied(0xF8),
        _ => None,
    }
}

fn is_branch(mn: &str) -> bool {
    matches!(
        mn,
        "BPL" | "BMI" | "BVC" | "BVS" | "BCC" | "BCS" | "BNE" | "BEQ"
    )
}

/// Operand shape before the zero page / absolute decision.
#[derive(Debug, Clone)]
enum Operand {
    None,
    Acc,
    Imm(String),
    /// Direct address with optional index register.
    Direct(String, Option<char>),
    Ind(String),
    IndX(String),
    IndY(String),
}

fn parse_operand(s: &str) -> Result<Operand, String> {
    let s = s.trim();
    if s.is_empty() {
        return Ok(Operand::None);
    }
    if s.eq_ignore_ascii_case("a") {
        return Ok(Operand::Acc);
    }
    if let Some(e) = s.strip_prefix('#') {
        return Ok(Operand::Imm(e.trim().to_string()));
    }
    if let Some(inner) = s.strip_prefix('(') {
        let up = inner.to_ascii_uppercase().replace(' ', "");
        if up.ends_with(",X)") {
            return Ok(Operand::IndX(strip_suffix_ci(inner, ",x)")));
        }
        if up.ends_with("),Y") {
            return Ok(Operand::IndY(strip_suffix_ci(inner, "),y")));
        }
        if let Some(e) = inner.trim_end().strip_suffix(')') {
            return Ok(Operand::Ind(e.trim().to_string()));
        }
        return Err(format!("bad indirect operand {s:?}"));
    }
    let compact = s.to_ascii_uppercase().replace(' ', "");
    for (suffix, reg) in [(",X", 'X'), (",Y", 'Y')] {
        if compact.ends_with(suffix) {
            let idx = s.rfind(',').unwrap();
            return Ok(Operand::Direct(s[..idx].trim().to_string(), Some(reg)));
        }
    }
    Ok(Operand::Direct(s.to_string(), None))
}

/// `inner` without a case-insensitive suffix like ",x)" (spaces ignored).
fn strip_suffix_ci(inner: &str, suffix: &str) -> String {
    let compact: String = inner.chars().filter(|c| !c.is_whitespace()).collect();
    let keep = compact.len() - suffix.len();
    compact[..keep].to_string()
}

#[derive(Default)]
struct Asm {
    symbols: HashMap<String, i64>,
    pc: u32,
    scope: String,
    out: HashMap<u16, u8>,
    /// Instruction sizes decided in pass 1, by line index.
    modes: HashMap<usize, Mode>,
    line_idx: usize,
}

impl Asm {
    fn pass(&mut self, lines: &[Line], emit: bool) -> Result<(), AsmError> {
        self.pc = 0;
        self.scope.clear();
        for (i, l) in lines.iter().enumerate() {
            self.line_idx = i;
            self.line(&l.text, emit).map_err(|msg| AsmError {
                file: l.file.clone(),
                line: l.no,
                msg,
            })?;
        }
        Ok(())
    }

    fn finish(self) -> Result<Image, AsmError> {
        let Some(&lo) = self.out.keys().min() else {
            return Ok(Image {
                origin: 0,
                bytes: vec![],
                symbols: self.symbols,
            });
        };
        let hi = *self.out.keys().max().unwrap();
        let mut bytes = vec![0xFF; (hi - lo) as usize + 1];
        for (a, b) in &self.out {
            bytes[(a - lo) as usize] = *b;
        }
        Ok(Image {
            origin: lo,
            bytes,
            symbols: self.symbols,
        })
    }

    fn qualify(&self, name: &str) -> String {
        if name.starts_with('@') {
            format!("{}{}", self.scope, name)
        } else {
            name.to_string()
        }
    }

    fn define(&mut self, name: &str, value: i64, emit: bool) -> Result<(), String> {
        if !name.starts_with('@') {
            self.scope = name.to_string();
        }
        let q = self.qualify(name);
        if !emit && self.symbols.contains_key(&q) {
            return Err(format!("symbol {q} defined twice"));
        }
        self.symbols.insert(q, value);
        Ok(())
    }

    fn put(&mut self, b: u8, emit: bool) -> Result<(), String> {
        if self.pc > 0xFFFF {
            return Err("address past $FFFF".into());
        }
        if emit && self.out.insert(self.pc as u16, b).is_some() {
            return Err(format!("address ${:04X} written twice", self.pc));
        }
        self.pc += 1;
        Ok(())
    }

    fn line(&mut self, text: &str, emit: bool) -> Result<(), String> {
        let mut rest = text;
        // Label?
        if let Some(colon) = label_end(rest) {
            let name = rest[..colon].trim();
            self.define(name, i64::from(self.pc), emit)?;
            rest = rest[colon + 1..].trim();
        }
        if rest.is_empty() {
            return Ok(());
        }
        // `* = expr` or `NAME = expr`
        if let Some(eq) = rest.find('=') {
            let (lhs, rhs) = (rest[..eq].trim(), rest[eq + 1..].trim());
            if lhs == "*" {
                return self.set_pc(rhs);
            }
            if is_ident(lhs) {
                let v = self.eval(rhs, true)?;
                // Constants are evaluated in pass 1 already; must not depend on forward refs.
                return self.define(lhs, v.ok_or("constant uses an undefined symbol")?, emit);
            }
        }
        let (word, args) = match rest.find(char::is_whitespace) {
            Some(i) => (&rest[..i], rest[i..].trim()),
            None => (rest, ""),
        };
        if let Some(dir) = word.strip_prefix('.') {
            return self.directive(&dir.to_ascii_lowercase(), args, emit);
        }
        self.instruction(&word.to_ascii_uppercase(), args, emit)
    }

    fn set_pc(&mut self, expr: &str) -> Result<(), String> {
        let v = self
            .eval(expr, true)?
            .ok_or("origin uses an undefined symbol")?;
        if !(0..=0xFFFF).contains(&v) {
            return Err(format!("origin {v} out of range"));
        }
        self.pc = v as u32;
        Ok(())
    }

    fn directive(&mut self, dir: &str, args: &str, emit: bool) -> Result<(), String> {
        match dir {
            "org" => self.set_pc(args),
            "byte" | "text" => {
                for item in split_args(args) {
                    if let Some(s) = string_lit(&item) {
                        for b in s.bytes() {
                            self.put(b, emit)?;
                        }
                    } else {
                        let v = self.eval(&item, emit)?.unwrap_or(0);
                        self.put(byte(v)?, emit)?;
                    }
                }
                Ok(())
            }
            "scr" => {
                for item in split_args(args) {
                    if let Some(s) = string_lit(&item) {
                        for c in s.chars() {
                            self.put(screen_code(c)?, emit)?;
                        }
                    } else {
                        let v = self.eval(&item, emit)?.unwrap_or(0);
                        self.put(byte(v)?, emit)?;
                    }
                }
                Ok(())
            }
            "word" => {
                for item in split_args(args) {
                    let v = self.eval(&item, emit)?.unwrap_or(0);
                    if !(-0x8000..=0xFFFF).contains(&v) {
                        return Err(format!("word value {v} out of range"));
                    }
                    let v = v as u16;
                    self.put(v as u8, emit)?;
                    self.put((v >> 8) as u8, emit)?;
                }
                Ok(())
            }
            "fill" => {
                let a = split_args(args);
                let n = self
                    .eval(a.first().ok_or(".fill needs a count")?, true)?
                    .ok_or(".fill count must be known")?;
                let v = match a.get(1) {
                    Some(e) => self.eval(e, emit)?.unwrap_or(0),
                    None => 0,
                };
                for _ in 0..n {
                    self.put(byte(v)?, emit)?;
                }
                Ok(())
            }
            _ => Err(format!("unknown directive .{dir}")),
        }
    }

    fn instruction(&mut self, mn: &str, args: &str, emit: bool) -> Result<(), String> {
        if opcode(mn, Mode::Imp).is_none()
            && opcode(mn, Mode::Abs).is_none()
            && opcode(mn, Mode::Imm).is_none()
            && opcode(mn, Mode::Rel).is_none()
            && opcode(mn, Mode::Acc).is_none()
        {
            return Err(format!("unknown mnemonic {mn}"));
        }
        let op = parse_operand(args)?;
        let (mode, expr) = if is_branch(mn) {
            match op {
                Operand::Direct(e, None) => (Mode::Rel, Some(e)),
                _ => return Err(format!("{mn} needs a target label")),
            }
        } else {
            match op {
                Operand::None => (
                    if opcode(mn, Mode::Imp).is_some() {
                        Mode::Imp
                    } else {
                        Mode::Acc
                    },
                    None,
                ),
                Operand::Acc => (Mode::Acc, None),
                Operand::Imm(e) => (Mode::Imm, Some(e)),
                Operand::Ind(e) => (Mode::Ind, Some(e)),
                Operand::IndX(e) => (Mode::IndX, Some(e)),
                Operand::IndY(e) => (Mode::IndY, Some(e)),
                Operand::Direct(e, idx) => {
                    let (zp, abs) = match idx {
                        None => (Mode::Zp, Mode::Abs),
                        Some('X') => (Mode::ZpX, Mode::AbsX),
                        _ => (Mode::ZpY, Mode::AbsY),
                    };
                    let mode = if emit {
                        *self.modes.get(&self.line_idx).unwrap_or(&abs)
                    } else {
                        let v = self.eval(&e, false)?;
                        let fits = v.is_some_and(|v| (0..=0xFF).contains(&v));
                        let m = if fits && opcode(mn, zp).is_some() {
                            zp
                        } else {
                            abs
                        };
                        self.modes.insert(self.line_idx, m);
                        m
                    };
                    (mode, Some(e))
                }
            }
        };
        let code = opcode(mn, mode).ok_or_else(|| format!("{mn} has no {mode:?} mode"))?;
        let start = self.pc;
        self.put(code, emit)?;
        let Some(e) = expr else {
            return Ok(());
        };
        let v = self.eval(&e, emit)?;
        match mode {
            Mode::Rel => {
                let target = v.unwrap_or(i64::from(start) + 2);
                let off = target - (i64::from(start) + 2);
                if emit && !(-128..=127).contains(&off) {
                    return Err(format!("branch out of range ({off})"));
                }
                self.put(off as i8 as u8, emit)
            }
            m if m.operand_len() == 1 => {
                let v = v.unwrap_or(0);
                if emit && !(-128..=0xFF).contains(&v) {
                    return Err(format!("operand {v} does not fit in a byte"));
                }
                self.put(v as u8, emit)
            }
            _ => {
                let v = v.unwrap_or(0);
                if emit && !(0..=0xFFFF).contains(&v) {
                    return Err(format!("address {v} out of range"));
                }
                self.put(v as u8, emit)?;
                self.put((v >> 8) as u8, emit)
            }
        }
    }

    /// Evaluate; `Ok(None)` when a symbol is not known yet. In the final pass
    /// (`strict`) unknown symbols are an error.
    fn eval(&self, expr: &str, strict: bool) -> Result<Option<i64>, String> {
        let toks = tokenize(expr)?;
        let mut p = Parser {
            toks: &toks,
            pos: 0,
            asm: self,
            strict,
        };
        let v = p.expr(0)?;
        if p.pos != toks.len() {
            return Err(format!(
                "unexpected {:?} in expression {expr:?}",
                toks[p.pos]
            ));
        }
        Ok(v)
    }
}

/// Position of the colon ending a leading label, if the line starts with one.
fn label_end(s: &str) -> Option<usize> {
    let colon = s.find(':')?;
    let name = s[..colon].trim();
    (is_ident(name) && !name.is_empty()).then_some(colon)
}

fn is_ident(s: &str) -> bool {
    let mut chars = s.chars();
    match chars.next() {
        Some(c) if c.is_ascii_alphabetic() || c == '_' || c == '@' => {}
        _ => return false,
    }
    chars.all(|c| c.is_ascii_alphanumeric() || c == '_')
}

fn byte(v: i64) -> Result<u8, String> {
    if (-128..=0xFF).contains(&v) {
        Ok(v as u8)
    } else {
        Err(format!("value {v} does not fit in a byte"))
    }
}

fn string_lit(s: &str) -> Option<String> {
    let s = s.trim();
    (s.len() >= 2 && s.starts_with('"') && s.ends_with('"')).then(|| s[1..s.len() - 1].to_string())
}

/// Split on commas outside string/char literals.
fn split_args(s: &str) -> Vec<String> {
    let mut out = Vec::new();
    let mut cur = String::new();
    let mut quote = None;
    for c in s.chars() {
        match (c, quote) {
            ('"' | '\'', None) => {
                quote = Some(c);
                cur.push(c);
            }
            (q, Some(open)) if q == open => {
                quote = None;
                cur.push(c);
            }
            (',', None) => out.push(std::mem::take(&mut cur).trim().to_string()),
            _ => cur.push(c),
        }
    }
    if !cur.trim().is_empty() {
        out.push(cur.trim().to_string());
    }
    out
}

/// C64 screen code (upper case / graphics set) for an ASCII character.
pub fn screen_code(c: char) -> Result<u8, String> {
    let c = c.to_ascii_uppercase();
    Ok(match c {
        '@' => 0,
        'A'..='Z' => c as u8 - b'A' + 1,
        '[' => 27,
        ']' => 29,
        ' '..='?' => c as u8,
        _ => return Err(format!("no screen code for {c:?}")),
    })
}

#[derive(Debug, Clone, PartialEq)]
enum Tok {
    Num(i64),
    Ident(String),
    Op(&'static str),
}

fn tokenize(s: &str) -> Result<Vec<Tok>, String> {
    let b = s.as_bytes();
    let mut i = 0;
    let mut out = Vec::new();
    while i < b.len() {
        let c = b[i] as char;
        if c.is_whitespace() {
            i += 1;
            continue;
        }
        let radix_num = |i: &mut usize, radix: u32| -> Result<i64, String> {
            let start = *i;
            while *i < b.len() && (b[*i] as char).is_digit(radix) {
                *i += 1;
            }
            i64::from_str_radix(&s[start..*i], radix).map_err(|e| format!("bad number: {e}"))
        };
        if c == '$' {
            i += 1;
            out.push(Tok::Num(radix_num(&mut i, 16)?));
        } else if c == '%' {
            i += 1;
            out.push(Tok::Num(radix_num(&mut i, 2)?));
        } else if c.is_ascii_digit() {
            out.push(Tok::Num(radix_num(&mut i, 10)?));
        } else if c == '\'' {
            let ch = s[i + 1..].chars().next().ok_or("empty char literal")?;
            if !s[i + 1 + ch.len_utf8()..].starts_with('\'') {
                return Err("unterminated char literal".into());
            }
            out.push(Tok::Num(ch as i64));
            i += 2 + ch.len_utf8();
        } else if c.is_ascii_alphabetic() || c == '_' || c == '@' {
            let start = i;
            i += 1;
            while i < b.len() && ((b[i] as char).is_ascii_alphanumeric() || b[i] == b'_') {
                i += 1;
            }
            out.push(Tok::Ident(s[start..i].to_string()));
        } else {
            let two = s.get(i..i + 2);
            let op: &'static str = match two {
                Some("<<") => "<<",
                Some(">>") => ">>",
                _ => match c {
                    '+' => "+",
                    '-' => "-",
                    '*' => "*",
                    '/' => "/",
                    '&' => "&",
                    '|' => "|",
                    '^' => "^",
                    '~' => "~",
                    '<' => "<",
                    '>' => ">",
                    '[' => "[",
                    ']' => "]",
                    _ => return Err(format!("unexpected character {c:?}")),
                },
            };
            i += op.len();
            out.push(Tok::Op(op));
        }
    }
    Ok(out)
}

struct Parser<'a> {
    toks: &'a [Tok],
    pos: usize,
    asm: &'a Asm,
    strict: bool,
}

fn binop_prec(op: &str) -> Option<u8> {
    Some(match op {
        "|" => 1,
        "^" => 2,
        "&" => 3,
        "<<" | ">>" => 4,
        "+" | "-" => 5,
        "*" | "/" => 6,
        _ => return None,
    })
}

impl Parser<'_> {
    fn expr(&mut self, min_prec: u8) -> Result<Option<i64>, String> {
        let mut lhs = self.unary()?;
        while let Some(Tok::Op(op)) = self.toks.get(self.pos) {
            let Some(prec) = binop_prec(op) else { break };
            if prec <= min_prec {
                break;
            }
            self.pos += 1;
            let rhs = self.expr(prec)?;
            lhs = match (lhs, rhs) {
                (Some(a), Some(b)) => Some(match *op {
                    "|" => a | b,
                    "^" => a ^ b,
                    "&" => a & b,
                    "<<" => a << b,
                    ">>" => a >> b,
                    "+" => a + b,
                    "-" => a - b,
                    "*" => a * b,
                    "/" => {
                        if b == 0 {
                            return Err("division by zero".into());
                        }
                        a / b
                    }
                    _ => unreachable!(),
                }),
                _ => None,
            };
        }
        Ok(lhs)
    }

    fn unary(&mut self) -> Result<Option<i64>, String> {
        let t = self.toks.get(self.pos).cloned().ok_or("missing operand")?;
        self.pos += 1;
        Ok(match t {
            Tok::Num(n) => Some(n),
            Tok::Ident(name) => {
                let q = self.asm.qualify(&name);
                match self.asm.symbols.get(&q) {
                    Some(v) => Some(*v),
                    None if self.strict => return Err(format!("undefined symbol {q}")),
                    None => None,
                }
            }
            Tok::Op("*") => Some(i64::from(self.asm.pc)),
            Tok::Op("[") => {
                let v = self.expr(0)?;
                if self.toks.get(self.pos) != Some(&Tok::Op("]")) {
                    return Err("missing ]".into());
                }
                self.pos += 1;
                v
            }
            Tok::Op(op @ ("<" | ">" | "-" | "~")) => {
                let v = self.unary()?;
                v.map(|v| match op {
                    "<" => v & 0xFF,
                    ">" => (v >> 8) & 0xFF,
                    "-" => -v,
                    _ => !v & 0xFFFF,
                })
            }
            t => return Err(format!("unexpected {t:?}")),
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn asm(src: &str) -> Image {
        assemble("test.s", src, &|_| None).unwrap_or_else(|e| panic!("{e}"))
    }

    #[test]
    fn modes_and_labels() {
        let img = asm("
            ZP = $FB
            * = $C000
        start:  lda #$01        ; imm
                sta ZP          ; zero page
                sta $D020       ; absolute
                lda (ZP),y
                sta (ZP,x)
                ldx table,y
                jmp (vec)
        @l:     dex
                bne @l
                asl
                rol a
                jsr start
                rts
        table:  .byte 1, 2, 'A', \"AB\"
        vec:    .word start, <start, >start
        ");
        assert_eq!(img.origin, 0xC000);
        assert_eq!(
            &img.bytes[..23],
            &[
                0xA9, 0x01, 0x85, 0xFB, 0x8D, 0x20, 0xD0, 0xB1, 0xFB, 0x81, 0xFB, 0xBE, 0x1A, 0xC0,
                0x6C, 0x1F, 0xC0, 0xCA, 0xD0, 0xFD, 0x0A, 0x2A, 0x20
            ]
        );
        assert_eq!(img.symbol("table"), Some(0xC01A));
        assert_eq!(&img.bytes[0x1A..0x1F], &[1, 2, 0x41, 0x41, 0x42]);
        assert_eq!(
            &img.bytes[0x1F..0x25],
            &[0x00, 0xC0, 0x00, 0x00, 0xC0, 0x00]
        );
    }

    #[test]
    fn expressions() {
        let img = asm("
            * = $1000
            A = 2 + 3 * 4
            B = [2 + 3] * 4
            C = $FF & ~$0F | %1 << 8
            .byte A, B, <C, >C, -1
            .scr \"AZ@ 0\"
        ");
        assert_eq!(img.bytes, vec![14, 20, 0xF0, 0x01, 0xFF, 1, 26, 0, 32, 48]);
    }

    #[test]
    fn errors_are_reported_with_lines() {
        let e = assemble("x.s", "  nop\n  lda nowhere\n", &|_| None).unwrap_err();
        assert_eq!(e.line, 2);
        assert!(e.msg.contains("undefined"));
        let e = assemble("x.s", "* = 0\nl: nop\n.fill 200\n bne l\n", &|_| None).unwrap_err();
        assert!(e.msg.contains("out of range"), "{e}");
        assert!(assemble("x.s", "sta #1", &|_| None).is_err());
    }

    #[test]
    fn include_and_fill() {
        let img = assemble("m.s", "* = $10\n.include \"f.s\"\n.fill 2, $EA", &|n| {
            (n == "f.s").then(|| ".byte 7".to_string())
        })
        .unwrap();
        assert_eq!(img.bytes, vec![7, 0xEA, 0xEA]);
        assert_eq!(img.window(0x0F, 5), vec![0xFF, 7, 0xEA, 0xEA, 0xFF]);
    }
}
