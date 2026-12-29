//! Compile the upstream tables into pointer-free entries for the target.
#[allow(dead_code)]
#[path = "src/generated/mod.rs"]
mod tables;

use std::collections::BTreeMap;
use std::fmt::Write;
use std::{env, fs, path::PathBuf};

use tables::*;

#[derive(Default)]
struct Strings {
    text: String,
    offsets: Vec<u16>,
    ids: BTreeMap<&'static str, u16>,
}

impl Strings {
    fn intern(&mut self, text: &'static str) -> u16 {
        *self.ids.entry(text).or_insert_with(|| {
            self.offsets.push(self.text.len().try_into().unwrap());
            self.text.push_str(text);
            // Index zero denotes a missing encoding.
            self.offsets.len().try_into().unwrap()
        })
    }

    fn emit(mut self, out: &mut String, name: &str) {
        self.offsets.push(self.text.len().try_into().unwrap());
        writeln!(
            out,
            "static {name}: Strings = Strings {{ text: {:?}, offsets: &{:?} }};",
            self.text, self.offsets
        )
        .unwrap();
    }
}

fn named<T: Copy>(
    out: &mut String,
    names: &mut Strings,
    name: &str,
    data: &phf::Map<&'static str, T>,
    mut value: impl FnMut(T) -> u16,
) {
    let mut rows = data.entries().map(|(&k, &v)| (k, v)).collect::<Vec<_>>();
    rows.sort_unstable_by_key(|row| row.0);
    let keys = rows.iter().map(|row| row.0).collect::<Vec<_>>();
    assert!(keys.windows(2).all(|pair| pair[0] != pair[1]));
    let hash = phf_generator::generate_hash(&keys);
    let entries = hash
        .map
        .into_iter()
        .map(|i| {
            let (key, v) = rows[i];
            (names.intern(key), value(v))
        })
        .collect::<Vec<_>>();
    writeln!(
        out,
        "static {name}: Named = Named {{ key: {}, disps: &{:?}, entries: &{entries:?} }};",
        hash.key, hash.disps
    )
    .unwrap();
}

fn main() {
    println!("cargo:rerun-if-changed=src/generated");
    let mut out = String::new();
    let mut names = Strings::default();
    let mut unicode = Strings::default();

    for (name, data) in [
        ("STANDARD", &standard::STANDARD),
        ("WIN_ANSI", &win_ansi::WIN_ANSI),
        ("SYMBOL", &symbol::SYMBOL),
        ("ZAPF_DING_BATS", &zapf_dings::ZAPF_DING_BATS),
        ("MAC_EXPERT", &mac_expert::MAC_EXPERT),
        ("MAC_ROMAN", &mac_roman::MAC_ROMAN),
        ("MAC_OS_ROMAN", &mac_os_roman::MAC_OS_ROMAN),
    ] {
        let mut codes = [0_u16; 256];
        for (&code, &text) in data.entries() {
            let slot = &mut codes[usize::from(code)];
            assert_eq!(*slot, 0);
            *slot = names.intern(text);
        }
        writeln!(out, "static {name}: [u16; 256] = {codes:?};").unwrap();
    }

    for (name, data) in [
        ("GLYPH_NAMES", &glyph_names::GLYPH_NAMES),
        ("TEX_GLYPH_NAMES", &tex_glyph_names::TEX_GLYPH_NAMES),
    ] {
        named(&mut out, &mut names, name, data, |s| unicode.intern(s));
    }
    named(
        &mut out,
        &mut names,
        "DINGBATS",
        &zapf_dings::GLYPH_NAMES,
        |c| c.try_into().unwrap(),
    );
    named(
        &mut out,
        &mut names,
        "MAC_INVERSE",
        &mac_roman::MAC_ROMAN_INVERSE,
        u16::from,
    );
    named(
        &mut out,
        &mut names,
        "MAC_OS_INVERSE",
        &mac_os_roman::MAC_OS_ROMAN_INVERSE,
        u16::from,
    );

    let mut reverse = glyph_names::REVERSE_GLYPH_NAMES
        .entries()
        .map(|(&ch, &s)| (u16::try_from(ch).unwrap(), names.intern(s)))
        .collect::<Vec<_>>();
    reverse.sort_unstable();
    writeln!(out, "static REVERSE: &[(u16, u16)] = &{reverse:?};").unwrap();

    names.emit(&mut out, "NAMES");
    unicode.emit(&mut out, "UNICODE");
    fs::write(
        PathBuf::from(env::var_os("OUT_DIR").unwrap()).join("tables.rs"),
        out,
    )
    .unwrap();
}
