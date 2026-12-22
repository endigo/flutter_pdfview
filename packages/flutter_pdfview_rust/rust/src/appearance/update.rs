//! Appends objects to a PDF as an incremental update (PDF 1.7 §7.5.6), so that hayro
//! reads them in place of the originals.
//!
//! Rewritten dictionaries are copied from their raw bytes and keep their object number,
//! so strings that an encrypted file stores encrypted stay readable.

use std::io::Write;

use hayro::hayro_syntax::object::{Name, ObjectIdentifier};

const MAX_NESTING: usize = 64;

pub(super) fn is_white_space(byte: u8) -> bool {
    matches!(byte, b' ' | b'\t' | b'\r' | b'\n' | b'\x0c' | b'\0')
}

fn is_delimiter(byte: u8) -> bool {
    matches!(
        byte,
        b'(' | b')' | b'<' | b'>' | b'[' | b']' | b'{' | b'}' | b'/' | b'%'
    )
}

fn skip_white_space(data: &[u8], mut pos: usize) -> usize {
    while let Some(&byte) = data.get(pos) {
        if is_white_space(byte) {
            pos += 1;
        } else if byte == b'%' {
            while data.get(pos).is_some_and(|&b| b != b'\r' && b != b'\n') {
                pos += 1;
            }
        } else {
            break;
        }
    }
    pos
}

fn token_end(data: &[u8], mut pos: usize) -> usize {
    while data
        .get(pos)
        .is_some_and(|&b| !is_white_space(b) && !is_delimiter(b))
    {
        pos += 1;
    }
    pos
}

fn is_unsigned(token: &[u8]) -> bool {
    !token.is_empty() && token.iter().all(u8::is_ascii_digit)
}

/// Returns where the object that starts at or after `pos` ends.
fn object_end(data: &[u8], pos: usize, nesting: usize) -> Option<usize> {
    if nesting > MAX_NESTING {
        return None;
    }
    let start = skip_white_space(data, pos);
    match *data.get(start)? {
        b'/' => Some(token_end(data, start + 1)),
        b'(' => literal_string_end(data, start),
        b'<' if data.get(start + 1) == Some(&b'<') => {
            let mut pos = start + 2;
            loop {
                pos = skip_white_space(data, pos);
                if data.get(pos..pos + 2)? == b">>" {
                    return Some(pos + 2);
                }
                pos = object_end(data, pos, nesting + 1)?;
            }
        }
        b'<' => Some(start + data[start..].iter().position(|&b| b == b'>')? + 1),
        b'[' => {
            let mut pos = start + 1;
            loop {
                pos = skip_white_space(data, pos);
                if *data.get(pos)? == b']' {
                    return Some(pos + 1);
                }
                pos = object_end(data, pos, nesting + 1)?;
            }
        }
        b')' | b'>' | b']' | b'{' | b'}' => None,
        _ => {
            let end = token_end(data, start);
            if end == start {
                return None;
            }
            if is_unsigned(&data[start..end]) {
                let generation = skip_white_space(data, end);
                let generation_end = token_end(data, generation);
                let keyword = skip_white_space(data, generation_end);
                if is_unsigned(&data[generation..generation_end])
                    && data.get(keyword) == Some(&b'R')
                    && token_end(data, keyword) == keyword + 1
                {
                    return Some(keyword + 1);
                }
            }
            Some(end)
        }
    }
}

fn literal_string_end(data: &[u8], start: usize) -> Option<usize> {
    let mut depth = 0usize;
    let mut pos = start;
    loop {
        match *data.get(pos)? {
            b'\\' => pos += 1,
            b'(' => depth += 1,
            b')' => {
                depth -= 1;
                if depth == 0 {
                    return Some(pos + 1);
                }
            }
            _ => {}
        }
        pos += 1;
    }
}

/// The top-level entries of a raw dictionary, as key without its slash and raw value.
pub(super) fn dict_entries(raw: &[u8]) -> Option<Vec<(&[u8], &[u8])>> {
    let mut pos = skip_white_space(raw, 0);
    if raw.get(pos..pos + 2)? != b"<<" {
        return None;
    }
    pos += 2;
    let mut entries = Vec::new();
    loop {
        pos = skip_white_space(raw, pos);
        if raw.get(pos..pos + 2)? == b">>" {
            return Some(entries);
        }
        if raw[pos] != b'/' {
            return None;
        }
        let key_end = token_end(raw, pos + 1);
        let value = skip_white_space(raw, key_end);
        let value_end = object_end(raw, value, 1)?;
        if entries.len() >= 65_536 {
            return None;
        }
        entries.push((&raw[pos + 1..key_end], &raw[value..value_end]));
        pos = value_end;
    }
}

fn find(haystack: &[u8], needle: &[u8]) -> Option<usize> {
    haystack.windows(needle.len()).position(|w| w == needle)
}

/// What an update needs from the trailer that it extends.
pub(super) struct Trailer<'a> {
    pub(super) last_section: usize,
    pub(super) size: u32,
    pub(super) carried: Vec<(&'a [u8], &'a [u8])>,
}

impl<'a> Trailer<'a> {
    /// Reads the trailer that `startxref` points to. In a damaged file it reads the last
    /// `trailer` instead and keeps the broken offset, so that hayro repairs the file as
    /// it did before, now with the update in it.
    pub(super) fn read(data: &'a [u8]) -> Option<Self> {
        let last_section = data
            .windows(9)
            .rposition(|w| w == b"startxref")
            .and_then(|keyword| {
                let start = skip_white_space(data, keyword + 9);
                std::str::from_utf8(&data[start..token_end(data, start)])
                    .ok()?
                    .parse::<usize>()
                    .ok()
            });
        let raw = last_section
            .and_then(|offset| trailer_at(data, offset))
            .or_else(|| {
                let keyword = data.windows(7).rposition(|w| w == b"trailer")?;
                let start = skip_white_space(data, keyword + 7);
                Some(&data[start..object_end(data, start, 0)?])
            })?;
        if raw.len() > 1 << 20 {
            return None;
        }
        let entries = dict_entries(raw)?;
        let size = match entries
            .iter()
            .find(|(key, _)| Name::new(key).as_deref() == Some(b"Size"))
        {
            Some((_, value)) => std::str::from_utf8(value).ok()?.parse().ok()?,
            None => 1,
        };
        let last_section = last_section.unwrap_or(0);
        let carried = entries
            .into_iter()
            .filter(|(key, _)| {
                matches!(
                    Name::new(key).as_deref(),
                    Some(b"Root" | b"Encrypt" | b"ID" | b"Info")
                )
            })
            .collect();
        Some(Self {
            last_section,
            size,
            carried,
        })
    }

    pub(super) fn carried_bytes(&self) -> usize {
        self.carried
            .iter()
            .map(|(key, value)| key.len() + value.len() + 2)
            .sum()
    }

    pub(super) fn is_encrypted(&self) -> bool {
        self.carried
            .iter()
            .any(|(key, _)| Name::new(key).as_deref() == Some(b"Encrypt"))
    }
}

/// The raw trailer dictionary of the cross-reference section at `offset`.
fn trailer_at(data: &[u8], offset: usize) -> Option<&[u8]> {
    let section = data.get(offset..)?;
    let start = skip_white_space(section, 0);
    let dict = if section[start..].starts_with(b"xref") {
        start + find(&section[start..], b"trailer")? + 7
    } else {
        let generation = skip_white_space(section, token_end(section, start));
        let keyword = skip_white_space(section, token_end(section, generation));
        if !section.get(keyword..)?.starts_with(b"obj") {
            return None;
        }
        keyword + 3
    };
    let dict = skip_white_space(section, dict);
    Some(&section[dict..object_end(section, dict, 0)?])
}

#[derive(Clone, Copy)]
enum Location {
    Offset(usize),
    ObjectStream(u32),
}

pub(super) struct Update {
    base: usize,
    bytes: Vec<u8>,
    offsets: Vec<(ObjectIdentifier, Location)>,
    encrypted: bool,
}

impl Update {
    pub(super) fn new(base: usize, encrypted: bool) -> Self {
        Self {
            base,
            bytes: b"\n".to_vec(),
            offsets: Vec::new(),
            encrypted,
        }
    }

    pub(super) fn checkpoint(&self) -> (usize, usize) {
        (self.bytes.len(), self.offsets.len())
    }

    pub(super) fn rollback(&mut self, (bytes, offsets): (usize, usize)) {
        self.bytes.truncate(bytes);
        self.offsets.truncate(offsets);
    }

    pub(super) fn size_bound(&self, extra_objects: usize) -> usize {
        // XRef header and footer, then a seven-byte row and up to two
        // ten-digit /Index numbers with spaces for each object, including XRef.
        self.bytes.len() + 256 + (self.offsets.len() + extra_objects + 1) * 29
    }

    pub(super) fn is_encrypted(&self) -> bool {
        self.encrypted
    }

    fn begin(&mut self, id: ObjectIdentifier) {
        self.offsets
            .push((id, Location::Offset(self.base + self.bytes.len())));
        let _ = writeln!(self.bytes, "{} {} obj", id.obj_number, id.gen_number);
    }

    pub(super) fn object(&mut self, id: ObjectIdentifier, body: &[u8]) {
        self.begin(id);
        self.bytes.extend_from_slice(body);
        self.bytes.extend_from_slice(b"\nendobj\n");
    }

    // Keep already-decoded strings inside an object stream. In a standalone
    // dictionary the reader would apply object-level decryption to them again.
    pub(super) fn member(
        &mut self,
        id: ObjectIdentifier,
        container: ObjectIdentifier,
        body: &[u8],
    ) {
        let mut data = format!("{} 0 ", id.obj_number).into_bytes();
        let entries = format!("/Type/ObjStm/N 1/First {}", data.len());
        data.extend_from_slice(body);
        self.stream(container, entries.as_bytes(), &data);
        self.offsets
            .push((id, Location::ObjectStream(container.obj_number)));
    }

    /// Adds a stream. In an encrypted file it uses the Identity crypt filter, because
    /// a reader decrypts every stream that does not name one.
    pub(super) fn stream(&mut self, id: ObjectIdentifier, entries: &[u8], data: &[u8]) {
        self.begin(id);
        self.bytes.extend_from_slice(b"<<");
        self.bytes.extend_from_slice(entries);
        if self.encrypted {
            self.bytes
                .extend_from_slice(b"/Filter[/Crypt]/DecodeParms[<</Name/Identity>>]");
        }
        let _ = write!(self.bytes, "/Length {}>>\nstream\n", data.len());
        self.bytes.extend_from_slice(data);
        self.bytes.extend_from_slice(b"\nendstream\nendobj\n");
    }

    /// Ends the incremental section with its cross-reference stream.
    pub(super) fn finish(
        mut self,
        trailer: &Trailer<'_>,
        xref: ObjectIdentifier,
    ) -> Option<Vec<u8>> {
        let xref_offset = self.base + self.bytes.len();
        self.offsets.push((xref, Location::Offset(xref_offset)));
        self.offsets.sort_unstable_by_key(|(id, _)| id.obj_number);
        if self
            .offsets
            .windows(2)
            .any(|pair| pair[0].0.obj_number == pair[1].0.obj_number)
        {
            return None;
        }
        let mut index = Vec::new();
        let mut rows = Vec::with_capacity(self.offsets.len() * 7);
        for &(id, location) in &self.offsets {
            if id.obj_number == 0 || id.obj_number > xref.obj_number {
                return None;
            }
            match index.last_mut() {
                Some((start, count)) if *start + *count == id.obj_number => *count += 1,
                _ => index.push((id.obj_number, 1)),
            }
            let (kind, position, field) = match location {
                Location::Offset(offset) => (
                    1,
                    u32::try_from(offset).ok()?,
                    u16::try_from(id.gen_number).ok()?,
                ),
                Location::ObjectStream(container) if id.gen_number == 0 => (2, container, 0),
                Location::ObjectStream(_) => return None,
            };
            rows.push(kind);
            rows.extend_from_slice(&position.to_be_bytes());
            rows.extend_from_slice(&field.to_be_bytes());
        }
        let size = trailer.size.max(xref.obj_number.checked_add(1)?);
        let _ = writeln!(self.bytes, "{} 0 obj", xref.obj_number);
        let _ = write!(
            self.bytes,
            "<</Type/XRef/Size {size}/W[1 4 2]/Prev {}/Index[",
            trailer.last_section
        );
        for (start, count) in index {
            let _ = write!(self.bytes, "{start} {count} ");
        }
        self.bytes.push(b']');
        for (key, value) in &trailer.carried {
            self.bytes.push(b'/');
            self.bytes.extend_from_slice(key);
            self.bytes.push(b' ');
            self.bytes.extend_from_slice(value);
        }
        let _ = write!(self.bytes, "/Length {}>>\nstream\n", rows.len());
        self.bytes.extend_from_slice(&rows);
        let _ = write!(
            self.bytes,
            "\nendstream\nendobj\nstartxref\n{xref_offset}\n%%EOF\n"
        );
        (self.bytes.len() <= super::MAX_UPDATE_BYTES).then_some(self.bytes)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_entries_with_nested_values_and_references() {
        let raw = b"<< /Type /Annot /Rect [1 2 3 4] /P 12 0 R /MK << /CA (a\\)b(c)) >> /V <414243> /F 4 >>";
        let entries = dict_entries(raw).unwrap();
        let keys: Vec<_> = entries.iter().map(|(k, _)| *k).collect();
        assert_eq!(keys, [&b"Type"[..], b"Rect", b"P", b"MK", b"V", b"F"]);
        assert_eq!(entries[2].1, b"12 0 R");
        assert_eq!(entries[3].1, &b"<< /CA (a\\)b(c)) >>"[..]);
        assert_eq!(entries[5].1, b"4");
    }

    #[test]
    fn refuses_unbalanced_or_deep_dictionaries() {
        assert!(dict_entries(b"<< /A [1 2 >>").is_none());
        assert!(dict_entries(b"<< /A (open >>").is_none());
        let deep = format!("<< /A {}{} >>", "[".repeat(100), "]".repeat(100));
        assert!(dict_entries(deep.as_bytes()).is_none());
    }

    #[test]
    fn refuses_duplicate_entries_and_invalid_generations() {
        let trailer = Trailer {
            size: 4,
            last_section: 32,
            carried: Vec::new(),
        };
        let xref = ObjectIdentifier::new(5, 0);
        let mut update = Update::new(128, false);
        update.object(ObjectIdentifier::new(1, 0), b"null");
        update.object(ObjectIdentifier::new(1, 1), b"null");
        assert!(update.finish(&trailer, xref).is_none());
        let mut update = Update::new(128, true);
        update.member(
            ObjectIdentifier::new(2, 1),
            ObjectIdentifier::new(4, 0),
            b"<<>>",
        );
        assert!(update.finish(&trailer, xref).is_none());
    }

    #[test]
    fn reads_classic_and_stream_trailers() {
        let classic = b"%PDF-1.4\nxref\n0 1\n0000000000 65535 f \ntrailer\n<< /Size 9 /Root 1 0 R /ID [<00><01>] >>\nstartxref\n9\n%%EOF";
        let trailer = Trailer::read(classic).unwrap();
        assert_eq!((trailer.last_section, trailer.size), (9, 9));
        assert_eq!(trailer.carried.len(), 2);
        assert!(!trailer.is_encrypted());

        let stream = b"%PDF-1.5\n7 0 obj\n<< /Type /XRef /Si#7Ae 8 /Ro#6Ft 1 0 R /En#63rypt 5 0 R >>\nstream\nendstream\nendobj\nstartxref\n9\n%%EOF";
        let trailer = Trailer::read(stream).unwrap();
        assert_eq!(trailer.size, 8);
        assert_eq!(trailer.carried.len(), 2);
        assert!(trailer.is_encrypted());
    }
}
