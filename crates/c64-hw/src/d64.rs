//! 1541 disk images (.d64): 35 tracks, 683 sectors of 256 bytes, block
//! availability map on track 18 sector 0, directory from 18/1. Written from
//! the documented disk format; no Commodore code.

/// Disk image size without error info.
pub const D64_LEN: usize = 683 * 256;
const DIR_TRACK: u8 = 18;
/// Sectors between two blocks of one file, as the 1541 spaces them.
const INTERLEAVE: u8 = 10;

pub fn sectors(track: u8) -> u8 {
    match track {
        1..=17 => 21,
        18..=24 => 19,
        25..=30 => 18,
        31..=35 => 17,
        _ => 0,
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum FileType {
    Del,
    Seq,
    Prg,
    Usr,
    Rel,
}

impl FileType {
    fn of(code: u8) -> FileType {
        match code & 7 {
            1 => FileType::Seq,
            2 => FileType::Prg,
            3 => FileType::Usr,
            4 => FileType::Rel,
            _ => FileType::Del,
        }
    }

    pub fn name(self) -> &'static str {
        match self {
            FileType::Del => "DEL",
            FileType::Seq => "SEQ",
            FileType::Prg => "PRG",
            FileType::Usr => "USR",
            FileType::Rel => "REL",
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Entry {
    /// PETSCII, without padding.
    pub name: Vec<u8>,
    pub kind: FileType,
    pub closed: bool,
    pub locked: bool,
    pub blocks: u16,
    start: (u8, u8),
    /// Where the 32-byte directory entry sits in the image.
    at: usize,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Disk {
    data: Vec<u8>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum DiskError {
    Full,
    Exists,
}

impl Disk {
    /// A freshly formatted disk. Names in PETSCII (= upper case ASCII).
    pub fn blank(name: &str, id: &str) -> Disk {
        let mut d = Disk {
            data: vec![0; D64_LEN],
        };
        let b = d.block_mut(DIR_TRACK, 0);
        b[0] = DIR_TRACK;
        b[1] = 1;
        b[2] = b'A';
        for t in 1..=35u8 {
            let n = sectors(t);
            let i = 4 * t as usize;
            let map = (1u32 << n) - 1;
            b[i] = n;
            b[i + 1..i + 4].copy_from_slice(&map.to_le_bytes()[..3]);
        }
        b[0x90..0xAB].fill(0xA0);
        for (i, c) in name.bytes().take(16).enumerate() {
            b[0x90 + i] = c;
        }
        for (i, c) in id.bytes().take(2).enumerate() {
            b[0xA2 + i] = c;
        }
        b[0xA5] = b'2';
        b[0xA6] = b'A';
        d.block_mut(DIR_TRACK, 1)[1] = 0xFF;
        d.take(DIR_TRACK, 0);
        d.take(DIR_TRACK, 1);
        d
    }

    /// Read a .d64 file (35 tracks, with or without error bytes).
    pub fn from_file(data: &[u8]) -> Result<Disk, String> {
        if data.len() != D64_LEN && data.len() != D64_LEN + 683 {
            return Err(format!(
                "{} bytes: not a 35-track .d64 disk image",
                data.len()
            ));
        }
        Ok(Disk {
            data: data[..D64_LEN].to_vec(),
        })
    }

    pub fn bytes(&self) -> &[u8] {
        &self.data
    }

    fn offset(track: u8, sector: u8) -> Option<usize> {
        if sector >= sectors(track) {
            return None;
        }
        let before: usize = (1..track).map(|t| sectors(t) as usize).sum();
        Some((before + sector as usize) * 256)
    }

    pub fn block(&self, track: u8, sector: u8) -> Option<&[u8]> {
        Self::offset(track, sector).map(|o| &self.data[o..o + 256])
    }

    /// Only for places that exist.
    fn block_mut(&mut self, track: u8, sector: u8) -> &mut [u8] {
        let o = Self::offset(track, sector).expect("sector exists");
        &mut self.data[o..o + 256]
    }

    pub fn name(&self) -> &[u8] {
        &self.block(DIR_TRACK, 0).expect("BAM")[0x90..0xA0]
    }

    /// The ID and the DOS type behind the name, as the directory shows them.
    pub fn id(&self) -> &[u8] {
        &self.block(DIR_TRACK, 0).expect("BAM")[0xA2..0xA7]
    }

    /// Free blocks, not counting the directory track.
    pub fn free_blocks(&self) -> u16 {
        let b = self.block(DIR_TRACK, 0).expect("BAM");
        (1..=35u8)
            .filter(|t| *t != DIR_TRACK)
            .map(|t| u16::from(b[4 * t as usize]))
            .sum()
    }

    fn is_free(&self, t: u8, s: u8) -> bool {
        let b = self.block(DIR_TRACK, 0).expect("BAM");
        b[4 * t as usize + 1 + s as usize / 8] & (1 << (s % 8)) != 0
    }

    fn set_free(&mut self, t: u8, s: u8, free: bool) {
        if s >= sectors(t) || self.is_free(t, s) == free {
            return;
        }
        let i = 4 * t as usize;
        let b = self.block_mut(DIR_TRACK, 0);
        b[i + 1 + s as usize / 8] ^= 1 << (s % 8);
        b[i] = if free {
            b[i].saturating_add(1)
        } else {
            b[i].saturating_sub(1)
        };
    }

    fn take(&mut self, t: u8, s: u8) {
        self.set_free(t, s, false);
    }

    /// The blocks of a chain, stopping at damage or a loop.
    fn chain(&self, start: (u8, u8)) -> Vec<(u8, u8)> {
        let mut out = Vec::new();
        let mut at = start;
        while let Some(b) = self.block(at.0, at.1) {
            if out.len() >= 683 {
                break;
            }
            out.push(at);
            if b[0] == 0 {
                break;
            }
            at = (b[0], b[1]);
        }
        out
    }

    /// Directory entries in order, scratched ones left out.
    pub fn entries(&self) -> Vec<Entry> {
        let mut out = Vec::new();
        for (t, s) in self.chain((DIR_TRACK, 1)) {
            let base = Self::offset(t, s).expect("in the chain");
            for i in 0..8 {
                let at = base + i * 32;
                let e = &self.data[at..at + 32];
                if e[2] == 0 {
                    continue;
                }
                let name = &e[5..21];
                let len = name.iter().position(|c| *c == 0xA0).unwrap_or(16);
                out.push(Entry {
                    name: name[..len].to_vec(),
                    kind: FileType::of(e[2]),
                    closed: e[2] & 0x80 != 0,
                    locked: e[2] & 0x40 != 0,
                    blocks: u16::from_le_bytes([e[30], e[31]]),
                    start: (e[3], e[4]),
                    at,
                });
            }
        }
        out
    }

    /// The first file whose name matches the pattern (`*`, `?`).
    pub fn find(&self, pattern: &[u8]) -> Option<Entry> {
        self.entries()
            .into_iter()
            .find(|e| matches(pattern, &e.name))
    }

    pub fn read(&self, e: &Entry) -> Vec<u8> {
        let mut out = Vec::new();
        for (t, s) in self.chain(e.start) {
            let b = self.block(t, s).expect("in the chain");
            let end = if b[0] == 0 { b[1].max(1) as usize } else { 255 };
            out.extend_from_slice(&b[2..=end.max(1)]);
        }
        out
    }

    /// The next free block for a file, near the directory like the 1541.
    fn next_free(&self, last: Option<(u8, u8)>) -> Option<(u8, u8)> {
        let from = |t: u8, first: u8| {
            (0..sectors(t))
                .map(move |i| (first + i) % sectors(t))
                .find(|s| self.is_free(t, *s))
                .map(|s| (t, s))
        };
        if let Some((t, s)) = last
            && let Some(b) = from(t, (s + INTERLEAVE) % sectors(t))
        {
            return Some(b);
        }
        (1..=17u8)
            .flat_map(|d| [DIR_TRACK - d, DIR_TRACK + d])
            .find_map(|t| from(t, 0))
    }

    pub fn write(&mut self, name: &[u8], kind: FileType, data: &[u8]) -> Result<(), DiskError> {
        if self.entries().iter().any(|e| e.name == name) {
            return Err(DiskError::Exists);
        }
        let before = self.data.clone();
        let done = self.try_write(name, kind, data);
        if done.is_err() {
            self.data = before;
        }
        done
    }

    fn try_write(&mut self, name: &[u8], kind: FileType, data: &[u8]) -> Result<(), DiskError> {
        let chunks: Vec<&[u8]> = if data.is_empty() {
            vec![&[13]] // the DOS writes a lone RETURN
        } else {
            data.chunks(254).collect()
        };
        let mut blocks = Vec::new();
        for _ in &chunks {
            let b = self
                .next_free(blocks.last().copied())
                .ok_or(DiskError::Full)?;
            self.take(b.0, b.1);
            blocks.push(b);
        }
        for (i, c) in chunks.iter().enumerate() {
            let link = match blocks.get(i + 1) {
                Some(n) => *n,
                None => (0, c.len() as u8 + 1),
            };
            let b = self.block_mut(blocks[i].0, blocks[i].1);
            b.fill(0);
            b[0] = link.0;
            b[1] = link.1;
            b[2..2 + c.len()].copy_from_slice(c);
        }
        let at = self.free_entry()?;
        let e = &mut self.data[at..at + 32];
        e[2..].fill(0); // bytes 0 and 1 link the directory blocks
        e[2] = 0x80
            | match kind {
                FileType::Seq => 1,
                FileType::Usr => 3,
                _ => 2,
            };
        (e[3], e[4]) = blocks[0];
        e[5..21].fill(0xA0);
        for (d, s) in e[5..21].iter_mut().zip(name) {
            *d = *s;
        }
        e[30..32].copy_from_slice(&(blocks.len() as u16).to_le_bytes());
        Ok(())
    }

    fn free_entry(&mut self) -> Result<usize, DiskError> {
        let dir = self.chain((DIR_TRACK, 1));
        for (t, s) in &dir {
            let base = Self::offset(*t, *s).expect("in the chain");
            if let Some(i) = (0..8).find(|i| self.data[base + i * 32 + 2] == 0) {
                return Ok(base + i * 32);
            }
        }
        // One more directory block, three sectors on.
        let last = *dir.last().ok_or(DiskError::Full)?;
        let s = (0..sectors(DIR_TRACK))
            .map(|i| (last.1 + 3 + i) % sectors(DIR_TRACK))
            .find(|s| self.is_free(DIR_TRACK, *s))
            .ok_or(DiskError::Full)?;
        self.take(DIR_TRACK, s);
        let b = self.block_mut(last.0, last.1);
        (b[0], b[1]) = (DIR_TRACK, s);
        let b = self.block_mut(DIR_TRACK, s);
        b.fill(0);
        b[1] = 0xFF;
        Ok(Self::offset(DIR_TRACK, s).expect("in the track"))
    }

    /// Delete every unlocked file that matches; how many went.
    pub fn scratch(&mut self, pattern: &[u8]) -> usize {
        let gone: Vec<Entry> = self
            .entries()
            .into_iter()
            .filter(|e| !e.locked && matches(pattern, &e.name))
            .collect();
        for e in &gone {
            for (t, s) in self.chain(e.start) {
                self.set_free(t, s, true);
            }
            self.data[e.at + 2] = 0;
        }
        gone.len()
    }

    pub fn rename(&mut self, e: &Entry, name: &[u8]) {
        let field = &mut self.data[e.at + 5..e.at + 21];
        field.fill(0xA0);
        for (d, s) in field.iter_mut().zip(name) {
            *d = *s;
        }
    }

    /// The directory as the BASIC program that `LOAD "$",8` receives.
    pub fn listing(&self) -> Vec<u8> {
        let mut out = vec![0x01, 0x04];
        let mut line = |number: u16, text: &[u8]| {
            out.extend_from_slice(&[1, 1]); // BASIC relinks the lines
            out.extend_from_slice(&number.to_le_bytes());
            out.extend_from_slice(text);
            out.push(0);
        };
        let printable = |b: &[u8]| -> Vec<u8> {
            b.iter()
                .map(|c| if *c == 0xA0 { b' ' } else { *c })
                .collect()
        };
        let mut head = vec![0x12, b'"'];
        head.extend(printable(self.name()));
        head.extend_from_slice(b"\" ");
        head.extend(printable(self.id()));
        line(0, &head);
        for e in self.entries() {
            let mut t = vec![b' '; 3 - e.blocks.max(1).ilog10().min(2) as usize];
            t.push(b'"');
            t.extend_from_slice(&e.name);
            t.push(b'"');
            t.resize(t.len() + 16 - e.name.len(), b' ');
            t.push(if e.closed { b' ' } else { b'*' });
            t.extend_from_slice(e.kind.name().as_bytes());
            t.push(if e.locked { b'<' } else { b' ' });
            line(e.blocks, &t);
        }
        line(self.free_blocks(), b"BLOCKS FREE.             ");
        out.extend_from_slice(&[0, 0]);
        out
    }
}

/// 1541 wildcards: `?` is any character, `*` the rest.
pub fn matches(pattern: &[u8], name: &[u8]) -> bool {
    for (i, p) in pattern.iter().enumerate() {
        match p {
            b'*' => return true,
            b'?' if i < name.len() => {}
            c if name.get(i) == Some(c) => {}
            _ => return false,
        }
    }
    pattern.len() == name.len()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn files_survive_the_image() {
        let mut d = Disk::blank("TOOLS", "RC");
        assert_eq!(d.free_blocks(), 664);
        let long: Vec<u8> = (0..10_000u32).map(|i| (i * 7) as u8).collect();
        d.write(b"LONG", FileType::Prg, &long).unwrap();
        d.write(b"EXACT", FileType::Seq, &long[..508]).unwrap();
        assert_eq!(
            d.write(b"LONG", FileType::Prg, &[1]),
            Err(DiskError::Exists)
        );
        let d = Disk::from_file(d.bytes()).unwrap();
        let e = d.find(b"LO*").unwrap();
        assert_eq!((e.blocks, e.kind), (40, FileType::Prg));
        assert_eq!(d.read(&e), long);
        assert_eq!(d.read(&d.find(b"EXACT").unwrap()), &long[..508]);
        assert_eq!(d.free_blocks(), 664 - 40 - 2);
        assert!(Disk::from_file(&long).is_err());
    }

    #[test]
    fn scratch_gives_the_blocks_back_and_a_full_disk_refuses() {
        let mut d = Disk::blank("X", "00");
        for i in 0..20u8 {
            d.write(&[b'A' + i], FileType::Prg, &[0; 600]).unwrap();
        }
        assert_eq!(d.entries().len(), 20, "a third directory block");
        assert_eq!(d.scratch(b"?"), 20);
        assert_eq!(d.free_blocks(), 664);
        let before = d.clone();
        assert_eq!(
            d.write(b"HUGE", FileType::Prg, &vec![0; 665 * 254]),
            Err(DiskError::Full)
        );
        assert_eq!(d, before);
        d.write(b"BIG", FileType::Prg, &vec![0; 664 * 254]).unwrap();
        assert_eq!(d.free_blocks(), 0);
    }

    #[test]
    fn listing_is_a_basic_program() {
        let mut d = Disk::blank("TOOLS", "RC");
        d.write(b"DEMO", FileType::Prg, &[0; 300]).unwrap();
        let l = d.listing();
        assert_eq!(&l[..2], [0x01, 0x04]);
        let text = String::from_utf8_lossy(&l).to_string();
        assert!(text.contains("\"TOOLS           \" RC 2A"), "{text:?}");
        assert!(text.contains("   \"DEMO\"             PRG "), "{text:?}");
        assert!(text.contains("BLOCKS FREE."));
        assert_eq!(&l[l.len() - 3..], [0, 0, 0]);
    }

    #[test]
    fn damaged_images_do_not_hang() {
        let mut d = Disk::blank("LOOP", "00");
        d.write(b"A", FileType::Prg, &[1; 300]).unwrap();
        let e = d.find(b"A").unwrap();
        let (t, s) = e.start;
        let b = d.block_mut(t, s);
        (b[0], b[1]) = (t, s);
        assert!(d.read(&e).len() <= 683 * 254);
        Disk::from_file(&vec![0xFF; D64_LEN]).unwrap().listing();
    }
}
