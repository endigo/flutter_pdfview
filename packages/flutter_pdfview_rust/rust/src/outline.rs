use std::collections::HashSet;

use hayro::hayro_syntax::{
    Pdf,
    object::{self, Dict, Object},
};
use serde::Serialize;

use crate::ERR_INTERNAL;
use crate::links::{Destinations, Target};

const MAX_ENTRIES: usize = 100_000;
const MAX_DEPTH: usize = 32;
/// For all titles and URIs together.
const MAX_TEXT: usize = 8 << 20;

#[derive(Serialize)]
struct Entry {
    title: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    page: Option<usize>,
    #[serde(skip_serializing_if = "Option::is_none")]
    target: Option<[f32; 2]>,
    #[serde(skip_serializing_if = "Option::is_none")]
    uri: Option<String>,
    #[serde(skip_serializing_if = "Vec::is_empty")]
    children: Vec<Entry>,
}

struct Reader<'a> {
    destinations: Destinations<'a>,
    /// Every entry is read once, so an outline that loops still ends.
    seen: HashSet<*const u8>,
    /// How much of [`MAX_TEXT`] is left. Reading ends for good when it runs out.
    text: usize,
}

impl<'a> Reader<'a> {
    /// The children of `parent`. What exceeds a limit is left out.
    fn children(&mut self, parent: &Dict<'a>, depth: usize) -> Vec<Entry> {
        let mut entries = Vec::new();
        if depth == MAX_DEPTH {
            return entries;
        }
        let mut next = self.entry(parent, b"First");
        while let Some(item) = next {
            if self.text == 0
                || self.seen.len() == MAX_ENTRIES
                || !self.seen.insert(item.data().as_ptr())
            {
                break;
            }
            let title = item.get::<object::String<'_>>(b"Title");
            // Before decoding, which makes it up to three times as long.
            if title.as_ref().is_some_and(|title| title.len() > self.text) {
                self.text = 0;
                break;
            }
            let title = title.map(|title| text_string(&title)).unwrap_or_default();
            let (page, target, uri) = match self.destinations.target(&item) {
                Some(Target::GoTo { page, point }) => (Some(page), point, None),
                Some(Target::Uri(uri)) => (None, None, Some(uri)),
                None => (None, None, None),
            };
            let length = title.len() + uri.as_ref().map_or(0, String::len);
            self.text = self.text.saturating_sub(length);
            if self.text == 0 {
                break;
            }
            entries.push(Entry {
                title,
                page,
                target,
                uri,
                children: self.children(&item, depth + 1),
            });
            next = self.entry(&item, b"Next");
        }
        entries
    }

    /// The entry `key` of `item` leads to. Hayro remembers the way to an object
    /// that `Dict::get` finds, which would grow with every sibling.
    fn entry(&self, item: &Dict<'a>, key: &[u8]) -> Option<Dict<'a>> {
        match self.destinations.object(item.get_raw(key)?)? {
            Object::Dict(entry) => Some(entry),
            _ => None,
        }
    }
}

/// Decodes a PDF text string: UTF-16 or UTF-8 with a byte order mark, or else
/// PDFDocEncoding.
fn text_string(bytes: &[u8]) -> String {
    if let Some(bytes) = bytes.strip_prefix(&[0xfe, 0xff]) {
        let units = bytes.as_chunks::<2>().0.iter();
        return char::decode_utf16(units.map(|b| u16::from_be_bytes(*b)))
            .map(|c| c.unwrap_or(char::REPLACEMENT_CHARACTER))
            .collect();
    }
    if let Some(bytes) = bytes.strip_prefix(&[0xef, 0xbb, 0xbf]) {
        return String::from_utf8_lossy(bytes).into_owned();
    }
    // Where PDFDocEncoding differs from Latin-1.
    const ACCENTS: [char; 8] = ['˘', 'ˇ', 'ˆ', '˙', '˝', '˛', '˚', '˜'];
    const SPECIAL: [char; 33] = [
        '•', '†', '‡', '…', '—', '–', 'ƒ', '⁄', '‹', '›', '−', '‰', '„', '“', '”', '‘', '’', '‚',
        '™', 'ﬁ', 'ﬂ', 'Ł', 'Œ', 'Š', 'Ÿ', 'Ž', 'ı', 'ł', 'œ', 'š', 'ž', '\u{fffd}', '€',
    ];
    bytes
        .iter()
        .map(|&b| match b {
            0x18..=0x1f => ACCENTS[b as usize - 0x18],
            0x80..=0xa0 => SPECIAL[b as usize - 0x80],
            _ => char::from(b),
        })
        .collect()
}

pub(super) fn extract(pdf: &Pdf) -> Result<Vec<u8>, i32> {
    let destinations = Destinations::new(pdf);
    let Some(root) = destinations.catalog.get::<Dict<'_>>(b"Outlines") else {
        return Ok(b"[]".to_vec());
    };
    let mut reader = Reader {
        destinations,
        seen: HashSet::new(),
        text: MAX_TEXT,
    };
    serde_json::to_vec(&reader.children(&root, 0)).map_err(|_| ERR_INTERNAL)
}
