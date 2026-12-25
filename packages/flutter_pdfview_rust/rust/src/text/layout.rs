//! Builds the text of a page from its glyphs, in the order in which the page draws them.
//!
//! Geometry decides what that order does not say: where words and lines end, which glyphs
//! only make others bold, and whether right-to-left text is stored from left to right.
//! Lines stay in the order of the page, because cells of a table and columns of text look
//! the same from here.

use std::collections::BinaryHeap;
use std::ops::Range;

use hayro::kurbo::{Affine, Point, Rect};

use super::{MAX_UNITS, letters::push_folded};

#[derive(Debug, Default)]
pub(super) struct PageText {
    text: String,
    /// Four edges for each UTF-16 unit of the text.
    boxes: Vec<f32>,
}

impl PageText {
    pub(super) fn to_json(&self) -> serde_json::Result<Vec<u8>> {
        // Most numbers take eight bytes or less.
        let mut json = Vec::with_capacity(self.text.len() + self.boxes.len() * 8 + 32);
        json.extend(b"{\"text\":");
        serde_json::to_writer(&mut json, &self.text)?;
        json.extend(b",\"boxes\":[");
        // Writing numbers takes longer than anything else here, and a character often
        // shares its top and bottom with the one before it, and its left with the right.
        let mut last = [
            (f32::NAN, 0..0),
            (f32::NAN, 0..0),
            (f32::NAN, 0..0),
            (f32::NAN, 0..0),
        ];
        for (i, value) in self.boxes.iter().enumerate() {
            if i > 0 {
                json.push(b',');
            }
            let start = json.len();
            let edge = i % 4;
            let same = [edge, edge ^ 2].into_iter().find(|e| last[*e].0 == *value);
            if let Some(same) = same {
                json.extend_from_within(last[same].1.clone());
            } else {
                serde_json::to_writer(&mut json, value)?;
            }
            last[edge] = (*value, start..json.len());
        }
        json.extend(b"]}");
        Ok(json)
    }
}

#[derive(Clone, Copy, PartialEq)]
enum Class {
    Space,
    /// Takes no room on the line, like a combining mark.
    Mark,
    Rtl,
    Ltr,
    Digit,
    Other,
}

impl Class {
    /// 1 for a letter that runs from right to left, -1 for one from left to right.
    fn direction(self) -> i64 {
        match self {
            Class::Rtl => 1,
            Class::Ltr => -1,
            _ => 0,
        }
    }
}

#[derive(Clone)]
struct Glyph {
    /// Left, top, right and bottom.
    bounds: [f32; 4],
    /// Where the glyph starts on the baseline, and the direction to where it ends.
    start: [f32; 2],
    axis: [f32; 2],
    length: f32,
    height: f32,
    text: Range<u32>,
    class: Class,
    invisible: bool,
    /// Has text of its own instead of that of its font.
    replaced: bool,
    /// Its font does not say which character it is.
    unknown: bool,
}

impl Glyph {
    fn is_letter(&self) -> bool {
        matches!(self.class, Class::Ltr | Class::Rtl)
    }

    /// How far the start of `next` lies along the baseline and below it.
    fn offset(&self, next: &Self) -> (f32, f32) {
        let [dx, dy] = [0, 1].map(|i| next.start[i] - self.start[i]);
        let [ax, ay] = self.axis;
        (dx * ax + dy * ay, dy * ax - dx * ay)
    }

    fn cosine(&self, next: &Self) -> f32 {
        self.axis[0] * next.axis[0] + self.axis[1] * next.axis[1]
    }

    /// The room between two glyphs of a line, whichever comes first on the page.
    fn gap(&self, next: &Self) -> f32 {
        let start = self.offset(next).0;
        let end = start + self.cosine(next) * next.length;
        (start.min(end) - self.length).max(-start.max(end))
    }
}

/// Text that stands for whatever is drawn while it is open.
pub(super) struct Replacement {
    first: usize,
    pub(super) text: String,
}

/// The glyphs of a page in the order in which it draws them.
#[derive(Default)]
pub(super) struct Glyphs {
    glyphs: Vec<Glyph>,
    text: String,
    units: usize,
    /// How many letters run from right to left, less those that run from left to right.
    rtl_letters: i64,
    has_rtl: bool,
    run: usize,
    places: Places,
    replacing: bool,
    /// Whether `clip` left out a glyph since the replacement began.
    clipped: bool,
}

impl Glyphs {
    /// Adds a glyph that `matrix` places on the page, `width` thousandths of an em wide.
    /// Leaves it out if nothing of its middle is inside `clip`. One without `text` only
    /// counts for a replacement, as the place of its text.
    pub(super) fn push(
        &mut self,
        matrix: Affine,
        width: f64,
        text: &str,
        clip: Rect,
        invisible: bool,
    ) {
        let unknown = text.is_empty();
        if (unknown && !self.replacing) || self.units >= MAX_UNITS {
            return;
        }
        let start = matrix * Point::ORIGIN;
        let advance = matrix * Point::new(width, 0.) - start;
        let height = (matrix * Point::new(0., 1000.) - start).length();
        // Hayro normalizes font metrics to 1000 units/em. Use an em box
        // around the baseline so spaces and descenders remain selectable.
        let bounds = matrix.transform_rect_bbox(Rect::new(0., -200., width, 800.));
        let length = advance.length();
        if !bounds.is_finite()
            || [bounds.x0, bounds.y0, bounds.x1, bounds.y1]
                .iter()
                .any(|c| c.abs() > 1e8)
            || !(0.0001..=1e7).contains(&height)
            || !(0.0..=1e7).contains(&length)
        {
            return;
        }
        // The em box is larger than most glyphs, so its edges may be in sight while the
        // glyph is not.
        let inside = bounds.x0 >= clip.x0
            && bounds.x1 <= clip.x1
            && bounds.y0 >= clip.y0
            && bounds.y1 <= clip.y1;
        let middle = if inside {
            bounds
        } else {
            matrix.transform_rect_bbox(Rect::new(width * 0.25, 0., width * 0.75, 500.))
        };
        if clip.is_zero_area()
            || middle.x1 < clip.x0
            || middle.x0 > clip.x1
            || middle.y1 < clip.y0
            || middle.y0 > clip.y1
        {
            self.clipped |= unknown || !text.trim().is_empty();
            return;
        }
        let from = self.text.len();
        if unknown {
            self.text.push(char::REPLACEMENT_CHARACTER);
        } else {
            text.chars().for_each(|c| push_folded(&mut self.text, c));
        }
        self.push_placed(
            Glyph {
                bounds: [bounds.x0, bounds.y0, bounds.x1, bounds.y1].map(|v| v as f32),
                start: [start.x, start.y].map(|v| v as f32),
                axis: [advance.x, advance.y].map(|v| (v / length) as f32),
                length: length as f32,
                height: height as f32,
                text: 0..0,
                class: Class::Mark,
                invisible,
                replaced: false,
                unknown,
            },
            from,
        );
    }

    /// Adds `glyph` with the text that starts at `from`.
    fn push_placed(&mut self, mut glyph: Glyph, from: usize) {
        let text = &self.text[from..];
        self.units += utf16_len(text);
        glyph.text = from as u32..self.text.len() as u32;
        if glyph.length >= 0.0001 {
            glyph.class = classify(text);
        }
        self.rtl_letters += glyph.class.direction();
        self.has_rtl |= glyph.class == Class::Rtl;
        self.glyphs.push(glyph);
    }

    /// Ends a run of glyphs that the page draws at once. A run that repeats glyphs at the
    /// same places only makes them bolder, or strokes what is already filled.
    pub(super) fn end_run(&mut self) {
        let start = std::mem::replace(&mut self.run, self.glyphs.len());
        let (known, run) = self.glyphs.split_at(start);
        let Some(first) = run.first() else { return };
        let repeated = self.places.any_near(first, |i| {
            known.get(i..i + run.len()).is_some_and(|others| {
                let mut pairs = run.iter().zip(others);
                pairs.all(|(glyph, other)| self.repeats(glyph, other))
            })
        });
        if repeated {
            self.truncate(start);
            self.run = start;
            return;
        }
        // Another run may repeat this one word by word.
        let mut starts_word = true;
        for i in start..self.glyphs.len() {
            if starts_word {
                self.places.insert(&self.glyphs[i], i);
            }
            starts_word = self.glyphs[i].class == Class::Space;
        }
    }

    fn repeats(&self, glyph: &Glyph, other: &Glyph) -> bool {
        let [x, y] = [0, 1].map(|i| glyph.start[i] - other.start[i]);
        let distance = tolerance(glyph);
        x * x + y * y <= distance * distance
            && (glyph.height - other.height).abs() < glyph.height * 0.1
            && self.text_of(glyph) == self.text_of(other)
    }

    fn truncate(&mut self, len: usize) {
        if let Some(first) = self.glyphs.get(len) {
            let from = first.text.start as usize;
            self.units -= utf16_len(&self.text[from..]);
            self.text.truncate(from);
            let removed = self.glyphs.drain(len..);
            self.rtl_letters -= removed.map(|g| g.class.direction()).sum::<i64>();
        }
    }

    pub(super) fn begin_replacement(&mut self, text: String) -> Replacement {
        self.replacing = true;
        self.clipped = false;
        Replacement {
            first: self.glyphs.len(),
            text,
        }
    }

    /// Replaces what was drawn since the replacement began, unless that takes more than a
    /// line or is partly hidden: there is no telling which part of the text belongs where.
    pub(super) fn end_replacement(&mut self, replacement: Replacement) {
        let first = replacement.first;
        if self.clipped || !self.replace(replacement) {
            self.forget_unknown(first);
        }
        self.replacing = false;
    }

    /// Leaves glyphs without a character out of the text, from `first` on.
    fn forget_unknown(&mut self, first: usize) {
        for glyph in self.glyphs.iter_mut().skip(first).filter(|g| g.unknown) {
            glyph.text.end = glyph.text.start;
            glyph.class = Class::Mark;
            glyph.unknown = false;
            self.units -= 1;
        }
    }

    fn replace(&mut self, replacement: Replacement) -> bool {
        let Some(glyphs) = self.glyphs.get(replacement.first..) else {
            return false;
        };
        let Some(first) = glyphs.iter().find(|g| g.class != Class::Mark) else {
            return false;
        };
        let mut folded = String::new();
        replacement
            .text
            .chars()
            .for_each(|c| push_folded(&mut folded, c));
        // Glyphs that say the same know better where each character is.
        if visible(&folded).eq(visible(&self.text[glyphs[0].text.start as usize..])) {
            return false;
        }
        // This one shows only at the end of a line, and then a glyph draws it.
        folded.retain(|c| c != SOFT_HYPHEN);
        let mut whole = first.clone();
        whole.replaced = true;
        whole.unknown = false;
        let (mut start, mut end) = (0f32, first.length);
        for glyph in glyphs.iter().filter(|g| g.class != Class::Mark) {
            let (along, below) = first.offset(glyph);
            if below.abs() > first.height * 0.55 || first.cosine(glyph) < 0.7 {
                return false;
            }
            start = start.min(along);
            end = end.max(along + glyph.length);
            let ([l, t, r, b], [l2, t2, r2, b2]) = (whole.bounds, glyph.bounds);
            whole.bounds = [l.min(l2), t.min(t2), r.max(r2), b.max(b2)];
            whole.height = whole.height.max(glyph.height);
        }
        for (from, axis) in whole.start.iter_mut().zip(first.axis) {
            *from += axis * start;
        }
        whole.length = end - start;
        self.truncate(replacement.first);
        self.run = replacement.first;
        if !folded.is_empty() && self.units < MAX_UNITS {
            let from = self.text.len();
            self.text.push_str(&folded);
            self.push_placed(whole, from);
        }
        self.end_run();
        true
    }

    pub(super) fn finish(mut self) -> PageText {
        if self.replacing {
            self.forget_unknown(0);
        }
        let mut output = PageText {
            text: String::with_capacity(self.text.len() + self.text.len() / 4),
            boxes: Vec::with_capacity(self.units * 4),
        };
        let mut line = Line::default();
        let mut start = 0;
        while start < self.glyphs.len() && output.boxes.len() < MAX_UNITS * 4 {
            let end = self.line_end(start);
            line.arrange(&self, start..end);
            line.write(&self, &mut output);
            start = end;
        }
        output
    }

    /// The end of the line that starts with glyph `first`.
    fn line_end(&self, first: usize) -> usize {
        let mut previous: Option<&Glyph> = None;
        let (mut alone, mut downwards) = (true, false);
        for (i, glyph) in self.glyphs.iter().enumerate().skip(first) {
            if glyph.class == Class::Mark {
                continue;
            }
            if let Some(last) = previous {
                if !downwards && same_line(last, glyph) {
                    alone = false;
                } else if (alone || downwards) && self.continues_downwards(last, i) {
                    downwards = true;
                } else {
                    return i;
                }
            }
            previous = Some(glyph);
        }
        self.glyphs.len()
    }

    /// Whether glyph `i` stands on its own right below `last`, as in vertical Chinese or
    /// Japanese text that is placed glyph by glyph.
    fn continues_downwards(&self, last: &Glyph, i: usize) -> bool {
        let glyph = &self.glyphs[i];
        let (along, below) = last.offset(glyph);
        along.abs() < last.height * 0.1
            && (0.9..1.12).contains(&(below / last.height))
            && last.cosine(glyph) > 0.99
            && [last, glyph].iter().all(|g| is_cjk(self.text_of(g)))
            && self.glyphs.get(i + 1).is_none_or(|next| {
                next.class == Class::Mark
                    || !same_line(glyph, next)
                    || glyph.gap(next) > glyph.height
            })
    }

    fn text_of(&self, glyph: &Glyph) -> &str {
        &self.text[glyph.text.start as usize..glyph.text.end as usize]
    }
}

const SOFT_HYPHEN: char = '\u{ad}';

/// What there is to see of a text, whichever kind of space or hyphen it has.
fn visible(text: &str) -> impl Iterator<Item = char> {
    text.chars()
        .filter(|c| !c.is_whitespace())
        .map(|c| match c {
            SOFT_HYPHEN | '\u{2010}' | '\u{2011}' => '-',
            _ => c,
        })
}

fn same_line(last: &Glyph, next: &Glyph) -> bool {
    let below = last.offset(next).1.abs();
    let height = last.height.max(next.height);
    if last.cosine(next).abs() < 0.7 {
        return false;
    }
    // A raised or lowered number may leave the line, but then it is small and close.
    below <= height * 0.55
        || (below < height * 0.95
            && last.height.min(next.height) < height * 0.8
            && (-0.15..0.3).contains(&(last.gap(next) / height)))
}

/// How far a glyph may be from another one that it repeats.
fn tolerance(glyph: &Glyph) -> f32 {
    let limit = glyph.height * 0.1;
    if glyph.class == Class::Mark {
        limit
    } else {
        limit.min(glyph.length * 0.4)
    }
}

/// Finds glyphs by their place on the page: a hash table that never looks at more than a
/// few entries.
#[derive(Default)]
struct Places {
    /// The hash of a place, and the index of its glyph plus one.
    slots: Vec<(u32, u32)>,
    used: usize,
}

const PROBES: usize = 16;

impl Places {
    /// The cell of a point, in a grid at least twice as wide as [`tolerance`].
    fn cell(glyph: &Glyph, shift: [f32; 2]) -> u32 {
        let size = f32::from_bits((glyph.height * 0.4).to_bits() & 0x7f80_0000);
        let [x, y] = [0, 1].map(|i| (glyph.start[i] / size + shift[i]).floor() as i32 as u32);
        let hash = (x.wrapping_mul(0x9e37_79b1) ^ y).wrapping_mul(0x85eb_ca6b);
        hash ^ (hash >> 15)
    }

    /// Whether `matches` accepts a glyph near this one.
    fn any_near(&self, glyph: &Glyph, matches: impl Fn(usize) -> bool) -> bool {
        if self.slots.is_empty() {
            return false;
        }
        for corner in [[-0.5, -0.5], [0.5, -0.5], [-0.5, 0.5], [0.5, 0.5]] {
            let cell = Self::cell(glyph, corner);
            for i in 0..PROBES {
                let (hash, index) = self.slots[(cell as usize + i) & (self.slots.len() - 1)];
                if index == 0 {
                    break;
                }
                if hash == cell && matches(index as usize - 1) {
                    return true;
                }
            }
        }
        false
    }

    fn insert(&mut self, glyph: &Glyph, index: usize) {
        if self.used * 2 >= self.slots.len() {
            let slots = vec![(0, 0); (self.slots.len() * 2).max(256)];
            let old = std::mem::replace(&mut self.slots, slots);
            self.used = 0;
            for slot in old.into_iter().filter(|(_, index)| *index != 0) {
                self.put(slot);
            }
        }
        self.put((Self::cell(glyph, [0.; 2]), index as u32 + 1));
    }

    fn put(&mut self, slot: (u32, u32)) {
        let mask = self.slots.len() - 1;
        if let Some(free) = (0..PROBES)
            .map(|i| (slot.0 as usize + i) & mask)
            .find(|at| self.slots[*at].1 == 0)
        {
            self.slots[free] = slot;
            self.used += 1;
        }
    }
}

/// Stands for a space that no glyph draws.
const SPACE: u32 = u32::MAX;
/// Marks a glyph that shows the mirror image of its character.
const MIRRORED: u32 = 1 << 31;

/// Sorts like `(first, second)`.
fn pair(first: u32, second: u32) -> u64 {
    u64::from(first) << 32 | u64::from(second)
}

/// Few lines need sorting, and a heap takes 3 KB less code than the sort of slices.
fn sorted(values: Vec<u64>) -> Vec<u64> {
    BinaryHeap::from(values).into_sorted_vec()
}

/// Sorts like `value`.
fn ordered(value: f32) -> u32 {
    let bits = value.to_bits();
    if value.is_sign_negative() {
        !bits
    } else {
        bits | 1 << 31
    }
}

/// The glyphs of a line in the order in which they are read. Kept between lines to reuse
/// its memory.
#[derive(Default)]
struct Line {
    order: Vec<u32>,
    /// Each a [`pair`] of a glyph and a mark that follows it.
    marks: Vec<u64>,
    /// The gap between each glyph of `order` and the one before it.
    gaps: Vec<f32>,
}

impl Line {
    fn arrange(&mut self, page: &Glyphs, range: Range<usize>) {
        let glyphs = &page.glyphs;
        self.order.clear();
        self.marks.clear();
        let indexes = range.start as u32..range.end as u32;
        if !page.has_rtl || !is_stored_visually(&glyphs[range.clone()]) {
            self.order.extend(indexes);
            self.space(page);
            return;
        }
        let axis = glyphs[range]
            .iter()
            .find(|g| g.class != Class::Mark)
            .cloned();
        let Some(axis) = axis else { return };
        self.order.extend(
            indexes
                .clone()
                .filter(|i| glyphs[*i as usize].class != Class::Mark),
        );
        self.attach_marks(glyphs, indexes);
        let place = |i: u32| axis.offset(&glyphs[i as usize]).0;
        let mut places: Vec<u64> = (0u32..)
            .zip(&self.order)
            .map(|(at, i)| pair(ordered(place(*i)), at))
            .collect();
        if !places.is_sorted() {
            places = sorted(places);
            let order = places.iter().map(|p| self.order[*p as u32 as usize]);
            self.order = order.collect();
        }
        self.space(page);
        self.reorder(page);
    }

    /// Combining marks belong to the letter that they are drawn on. Shaping engines draw
    /// them before it in right-to-left text.
    fn attach_marks(&mut self, glyphs: &[Glyph], indexes: Range<u32>) {
        let mut next = 0;
        for mark in indexes.filter(|i| glyphs[*i as usize].class == Class::Mark) {
            while self.order.get(next).is_some_and(|i| *i < mark) {
                next += 1;
            }
            let distance = |i: &u32| {
                let letter = &glyphs[*i as usize];
                let along = letter.offset(&glyphs[mark as usize]).0;
                (-along).max(along - letter.length).max(0.)
            };
            let after = self.order.get(next);
            let before = next.checked_sub(1).map(|i| &self.order[i]);
            let letter = match (before, after) {
                (Some(before), Some(after)) => {
                    let slack = glyphs[mark as usize].height * 0.02;
                    if distance(after) <= distance(before) + slack {
                        after
                    } else {
                        before
                    }
                }
                (Some(only), None) | (None, Some(only)) => only,
                (None, None) => continue,
            };
            // Marks drawn before their letter are in reverse as well.
            let place = if mark < *letter {
                u32::MAX - mark
            } else {
                mark
            };
            self.marks.push(pair(*letter, place));
        }
        self.marks = sorted(std::mem::take(&mut self.marks));
    }

    /// Adds the spaces that are not drawn, and leaves out those that are drawn over.
    fn space(&mut self, page: &Glyphs) {
        let glyphs = &page.glyphs;
        let mut counts = [0; Spacing::BUCKETS];
        self.gaps.clear();
        let mut last: Option<&Glyph> = None;
        for i in &self.order {
            let glyph = &glyphs[*i as usize];
            let mut gap = 0.;
            if glyph.class != Class::Mark {
                if let Some(last) = last {
                    gap = last.gap(glyph);
                    if last.is_letter() && glyph.is_letter() {
                        let part = gap / last.height.max(glyph.height);
                        let bucket = ((part - Spacing::LOWEST) * 100.) as usize;
                        counts[bucket.min(Spacing::BUCKETS - 1)] += 1;
                    }
                }
                last = Some(glyph);
            }
            self.gaps.push(gap);
        }
        let spacing = Spacing::of(&counts);
        // Most lines need no change, and only then is there something to move.
        let mut spaced = Vec::new();
        let mut copied = 0;
        let mut last: Option<(&Glyph, usize)> = None;
        let mut before: Option<&Glyph> = None;
        for (at, (i, gap)) in self.order.iter().zip(&self.gaps).enumerate() {
            let glyph = &glyphs[*i as usize];
            if glyph.class == Class::Mark {
                continue;
            }
            if let Some((last, last_at)) = last {
                if last.class == Class::Space {
                    let hidden = glyph.class != Class::Space
                        && !glyph.invisible
                        && *gap < last.length * -0.75
                        && before.is_some_and(|b| {
                            b.class != Class::Space && b.gap(glyph) < spacing.limit(b, glyph)
                        });
                    if hidden {
                        spaced.extend_from_slice(&self.order[copied..last_at]);
                        copied = last_at + 1;
                    }
                } else if glyph.class != Class::Space && *gap > spacing.limit(last, glyph) {
                    spaced.extend_from_slice(&self.order[copied..at]);
                    spaced.push(SPACE);
                    copied = at;
                }
            }
            before = last.map(|l| l.0);
            last = Some((glyph, at));
        }
        if copied > 0 {
            spaced.extend_from_slice(&self.order[copied..]);
            self.order = spaced;
        }
    }

    /// Turns a line from the order on the page, left to right, into the order of reading.
    fn reorder(&mut self, page: &Glyphs) {
        let class = |i: &u32| class_at(page, *i);
        let strong = |c: &Class| matches!(c, Class::Rtl | Class::Ltr);
        let first = self.order.iter().map(class).find(strong);
        let last = self.order.iter().rev().map(class).find(strong);
        let rtl = if first == last {
            first == Some(Class::Rtl)
        } else {
            page.rtl_letters > 0
        };
        if rtl {
            reverse(page, &mut self.order);
            return;
        }
        let mut start = 0;
        while start < self.order.len() {
            if class(&self.order[start]) != Class::Rtl {
                start += 1;
                continue;
            }
            let mut end = start + 1;
            for (i, index) in self.order.iter().enumerate().skip(end) {
                match class(index) {
                    Class::Rtl => end = i + 1,
                    Class::Ltr => break,
                    _ => {}
                }
            }
            reverse(page, &mut self.order[start..end]);
            // Up to the next left-to-right letter there is nothing left to find.
            start = end;
        }
    }

    fn write(&self, page: &Glyphs, output: &mut PageText) {
        let mut starts_line = !output.text.is_empty() && !output.text.ends_with('\n');
        for item in &self.order {
            // Room for a line break or a space, and for the glyph.
            let room = MAX_UNITS.saturating_sub(output.boxes.len() / 4 + 1);
            if *item == SPACE {
                if room > 0 {
                    output.text.push(' ');
                    output.boxes.extend([0.; 4]);
                }
                continue;
            }
            let index = item & !MIRRORED;
            let glyph = &page.glyphs[index as usize];
            let text = page.text_of(glyph);
            if text.len() > room && utf16_len(text) > room {
                return;
            }
            if starts_line && !text.starts_with('\n') {
                output.text.push('\n');
                output.boxes.extend([0.; 4]);
            }
            starts_line = false;
            write_glyph(glyph, text, item & MIRRORED != 0, output);
            if !self.marks.is_empty() {
                let first = self.marks.partition_point(|m| *m < pair(index, 0));
                let own = self.marks[first..]
                    .iter()
                    .take_while(|m| (*m >> 32) as u32 == index);
                for mark in own {
                    let place = *mark as u32;
                    let mark = if place >= MIRRORED {
                        u32::MAX - place
                    } else {
                        place
                    };
                    let mark = &page.glyphs[mark as usize];
                    let text = page.text_of(mark);
                    if output.boxes.len() / 4 + text.len() > MAX_UNITS {
                        return;
                    }
                    write_glyph(mark, text, false, output);
                }
            }
        }
    }
}

fn write_glyph(glyph: &Glyph, text: &str, mirrored: bool, output: &mut PageText) {
    if glyph.class == Class::Mark {
        output.text.push_str(text);
        let units = utf16_len(text);
        output.boxes.resize(output.boxes.len() + units * 4, 0.);
        return;
    }
    let mut chars = text.chars();
    if let (Some(c), None) = (chars.next(), chars.next()) {
        output.text.push(if mirrored { mirror(c) } else { c });
        for _ in 0..c.len_utf16() {
            output.boxes.extend(glyph.bounds);
        }
        return;
    }
    // Share the width among the characters.
    let count = text.chars().count();
    let step = glyph.axis.map(|a| a * glyph.length / count as f32);
    let [l, t, r, b] = glyph.bounds;
    let [across, down] = step.map(|s| s * (count - 1) as f32);
    let first = [
        l - across.min(0.),
        t - down.min(0.),
        r - across.max(0.),
        b - down.max(0.),
    ];
    output.text.push_str(text);
    for (i, c) in text.chars().enumerate() {
        let at = if glyph.class == Class::Rtl {
            count - 1 - i
        } else {
            i
        } as f32;
        for _ in 0..c.len_utf16() {
            let edges = [0, 1, 2, 3].map(|edge| first[edge] + step[edge % 2] * at);
            output.boxes.extend(edges);
        }
    }
}

/// Whether the right-to-left letters of a line follow each other from left to right.
fn is_stored_visually(glyphs: &[Glyph]) -> bool {
    let mut last: Option<&Glyph> = None;
    let mut spaced = false;
    // Neighbours decide. Letters with a space or a number between them do only if there
    // are none, because words may follow each other in the other direction than their
    // letters.
    let (mut neighbours, mut words) = (0i64, 0i64);
    for glyph in glyphs {
        match glyph.class {
            Class::Rtl => {
                if let Some(last) = last {
                    let direction = last.offset(glyph).0.signum() as i64;
                    if spaced {
                        words += direction;
                    } else {
                        neighbours += direction;
                    }
                }
                last = Some(glyph);
                spaced = false;
            }
            Class::Ltr => last = None,
            Class::Mark => {}
            _ => spaced = true,
        }
    }
    neighbours > 0 || (neighbours == 0 && words > 0)
}

/// Reverses text that runs from right to left, except for the words and numbers in it that
/// do not.
fn reverse(page: &Glyphs, order: &mut [u32]) {
    let class = |i: u32| class_at(page, i);
    let char_at = |i: u32| {
        let glyph = page.glyphs.get((i & !MIRRORED) as usize);
        glyph.and_then(|g| page.text_of(g).chars().next())
    };
    // Next to Arabic, a percent or currency sign does not belong to the number.
    let hebrew = !order
        .iter()
        .any(|i| matches!(char_at(*i), Some('\u{600}'..='\u{8ff}')));
    let is_sign = |i: u32| hebrew && matches!(char_at(i), Some('%' | '$' | '€' | '£' | '₪' | '°'));

    let mut start = 0;
    let mut done = 0;
    while start < order.len() {
        let mut end = start + 1;
        match class(order[start]) {
            Class::Rtl => {}
            Class::Ltr | Class::Digit => {
                let mut letters = class(order[start]) == Class::Ltr;
                for (i, index) in order.iter().enumerate().skip(end) {
                    let joined = match class(*index) {
                        Class::Rtl => break,
                        Class::Ltr => true,
                        Class::Digit => {
                            letters
                                || i == end
                                || (i == end + 1
                                    && matches!(
                                        char_at(order[end]),
                                        Some('.' | ',' | ':' | '/' | '-' | '٫' | '٬')
                                    ))
                        }
                        _ => continue,
                    };
                    if !joined {
                        break;
                    }
                    letters |= class(*index) == Class::Ltr;
                    end = i + 1;
                }
                if class(order[end - 1]) == Class::Digit && end < order.len() && is_sign(order[end])
                {
                    end += 1;
                }
                if class(order[start]) == Class::Digit && start > done && is_sign(order[start - 1])
                {
                    start -= 1;
                    order[start] &= !MIRRORED;
                }
                order[start..end].reverse();
                done = end;
            }
            _ => {
                // Fonts name what a glyph shows, other text names what it means.
                let glyph = page.glyphs.get(order[start] as usize);
                if glyph.is_some_and(|g| !g.replaced) {
                    order[start] |= MIRRORED;
                }
            }
        }
        start = end;
    }
    order.reverse();
}

fn class_at(page: &Glyphs, index: u32) -> Class {
    match page.glyphs.get(index as usize) {
        Some(glyph) => glyph.class,
        None => Class::Space,
    }
}

fn mirror(c: char) -> char {
    const PAIRS: [char; 12] = ['(', ')', '[', ']', '{', '}', '<', '>', '«', '»', '‹', '›'];
    match PAIRS.iter().position(|p| *p == c) {
        Some(i) => PAIRS[i ^ 1],
        None => c,
    }
}

/// How far apart the letters of a line are.
struct Spacing {
    letters: f32,
    word: f32,
}

impl Spacing {
    /// Gaps are counted in hundredths of the height, from -0.16 up.
    const BUCKETS: usize = 64;
    const LOWEST: f32 = -0.16;

    fn of(counts: &[u32; Self::BUCKETS]) -> Self {
        let total = counts.iter().sum::<u32>();
        let usual = Self {
            letters: 0.,
            word: 0.16,
        };
        if total < 4 {
            return usual;
        }
        // Three out of four letters are at least this far from the next one.
        let mut left = total / 4;
        let quarter = counts.iter().position(|count| {
            let found = *count > left;
            left = left.saturating_sub(*count);
            found
        });
        let quarter = quarter.unwrap_or(0);
        let letters = (quarter as f32 / 100. + Self::LOWEST).max(0.);
        // That far apart they are words or cells of a table.
        if letters > 0.35 {
            return usual;
        }
        // Where nothing is a little wider than usual, a word needs less room.
        let empty = counts[(quarter + 4).min(Self::BUCKETS)..(quarter + 14).min(Self::BUCKETS)]
            .iter()
            .all(|count| *count == 0);
        Self {
            letters,
            word: if empty { 0.14 } else { 0.16 },
        }
    }

    /// The widest gap between two glyphs of a word.
    fn limit(&self, last: &Glyph, next: &Glyph) -> f32 {
        // Numbers next to each other are more often cells of a table than spaced letters.
        let letters = if (last.class, next.class) == (Class::Digit, Class::Digit) {
            0.
        } else {
            self.letters
        };
        // Signs in a formula or an ellipsis have room around them without being words.
        let word = if last.is_letter() && next.is_letter() {
            self.word
        } else {
            0.16
        };
        (letters + word) * last.height.max(next.height)
    }
}

fn utf16_len(text: &str) -> usize {
    match text.len() {
        1 => 1,
        _ => text.encode_utf16().count(),
    }
}

fn classify(text: &str) -> Class {
    let mut class = Class::Space;
    for c in text.chars() {
        let own = match c {
            '0'..='9' | '\u{660}'..='\u{669}' | '\u{6f0}'..='\u{6f9}' => Class::Digit,
            'a'..='z' | 'A'..='Z' => Class::Ltr,
            '\u{590}'..='\u{8ff}' | '\u{fb1d}'..='\u{fdff}' | '\u{fe70}'..='\u{fefc}'
                if c.is_alphabetic() =>
            {
                Class::Rtl
            }
            _ if c.is_whitespace() => continue,
            _ if c.is_alphabetic() => Class::Ltr,
            _ => Class::Other,
        };
        match own {
            Class::Rtl | Class::Ltr => return own,
            Class::Digit => class = own,
            _ if class == Class::Space => class = own,
            _ => {}
        }
    }
    class
}

fn is_cjk(text: &str) -> bool {
    text.chars().all(|c| {
        matches!(u32::from(c), 0x2e80..=0x9fff | 0xac00..=0xd7af | 0xf900..=0xfaff
            | 0xfe30..=0xfe4f | 0xff00..=0xffef | 0x2_0000..=0x3_ffff)
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    const PAGE: Rect = Rect::new(0., 0., 600., 800.);

    #[derive(Default)]
    struct Page(Glyphs);

    impl Page {
        /// Draws each part as a run of its own, 10 points high and with letters 5 points
        /// wide, from (x, y) on.
        fn draw(mut self, parts: &[(f64, f64, &str)]) -> Self {
            for (x, y, text) in parts {
                self = self.sized(10., *x, *y, text);
            }
            self
        }

        fn sized(mut self, size: f64, x: f64, y: f64, text: &str) -> Self {
            let mut x = x;
            for c in text.chars() {
                // Combining marks take no room.
                let width = if matches!(c, '\u{5b0}'..='\u{5c7}' | '\u{64b}'..='\u{652}') {
                    0.
                } else {
                    500.
                };
                self.glyph(size, x, y, width, c.encode_utf8(&mut [0; 4]));
                x += width * size / 1000.;
            }
            self.0.end_run();
            self
        }

        fn glyph(&mut self, size: f64, x: f64, y: f64, width: f64, text: &str) {
            let scale = size / 1000.;
            let matrix = Affine::new([scale, 0., 0., -scale, x, y]);
            self.0.push(matrix, width, text, PAGE, false);
        }

        /// Draws the glyphs of one line, each this far after the last.
        fn spaced(mut self, step: f64, text: &str) -> Self {
            for (i, c) in text.chars().enumerate() {
                self = self.sized(10., 10. + step * i as f64, 100., c.encode_utf8(&mut [0; 4]));
            }
            self
        }

        fn output(self) -> PageText {
            let output = self.0.finish();
            assert_eq!(output.boxes.len(), output.text.encode_utf16().count() * 4);
            output
        }

        fn text(self) -> String {
            self.output().text
        }
    }

    fn line(text: &str) -> String {
        Page::default().draw(&[(10., 100., text)]).text()
    }

    /// Where the box of each character starts.
    fn lefts(output: &PageText) -> Vec<f32> {
        output.boxes.iter().step_by(4).copied().collect()
    }

    #[test]
    fn right_to_left_lines_stored_from_left_to_right() {
        for (stored, read) in [
            ("םלוע םולש", "שלום עולם"),
            ("(ןשי) 123 רפסמ", "מספר 123 (ישן)"),
            ("ףוס PDF 1.7, 12.50% לש", "של PDF 1.7, 12.50% סוף"),
            ("ב 12:30 34 א", "א 34 12:30 ב"),
            ("ב $12 א", "א $12 ב"),
            // Both ends decide which way the line runs.
            ("see םלוע םולש (page 2)", "see שלום עולם (page 2)"),
            // Presentation forms, with lam-alef as one glyph.
            ("\u{fee1}\u{fefc}\u{feb3}", "سلام"),
        ] {
            assert_eq!(line(stored), read);
        }
    }

    #[test]
    fn boxes_stay_with_their_characters_in_either_order() {
        let output = Page::default().draw(&[(10., 100., "12 בא")]).output();
        assert_eq!(output.text, "אב 12");
        assert_eq!(lefts(&output), [30., 25., 20., 10., 15.]);
        // The parts of one glyph run from right to left as well.
        let output = Page::default()
            .draw(&[(10., 100., "\u{fefc}\u{feb3}")])
            .output();
        assert_eq!(output.text, "سلا");
        assert_eq!(lefts(&output), [15., 12.5, 10.]);
    }

    #[test]
    fn right_to_left_text_in_logical_order_stays() {
        let mut page = Page::default();
        for (x, text) in [(50., "ש"), (45., "ל"), (40., " "), (35., "ב"), (30., "ג")] {
            page = page.sized(10., x, 100., text);
        }
        assert_eq!(page.text(), "של בג");
        // The words follow each other from right to left, their letters do not.
        let words = [(50., 100., "םולש"), (45., 100., " "), (25., 100., "םלוע")];
        assert_eq!(Page::default().draw(&words).text(), "שלום עולם");
        let gap = [(10., 100., "א"), (5., 100., "ב"), (-5., 100., "ג")];
        assert_eq!(Page::default().draw(&gap).text(), "אב");
    }

    #[test]
    fn marks_stay_with_their_letter() {
        // Shaping engines draw the marks of a letter before it when they go left to right.
        assert_eq!(line("ב\u{5b8}\u{5bc}א"), "א\u{5bc}\u{5b8}ב");
        assert_eq!(line("ab"), "ab");
    }

    #[test]
    fn repeated_glyphs_count_once() {
        let twice = |dx: f64| {
            let parts = [(10., 100., "all seen"), (10. + dx, 100., "all seen")];
            Page::default().draw(&parts).text()
        };
        assert_eq!(twice(0.), "all seen");
        assert_eq!(twice(0.4), "all seen");
        assert_ne!(twice(5.), "all seen");
        // Word by word on top of the whole line, with a line in between.
        let words = [
            (10., 100., "all seen"),
            (10., 112., "x"),
            (30.3, 100., "seen"),
        ];
        assert_eq!(Page::default().draw(&words).text(), "all seen\nx");
        // Glyph by glyph, with a real double letter.
        let mut page = Page::default();
        for (i, c) in ["b", "a", "l", "l"].iter().enumerate() {
            let x = 10. + 5. * i as f64;
            page = page.draw(&[(x, 100., c), (x + 0.3, 100., c)]);
        }
        assert_eq!(page.text(), "ball");
        // A run that repeats only in part is something else.
        let other = [(10., 100., "ab"), (10., 100., "ac")];
        assert!(Page::default().draw(&other).text().ends_with("ac"));
    }

    #[test]
    fn words_depend_on_the_spacing_of_their_line() {
        // Letters 5 points wide, so 7.5 leaves a quarter of an em.
        assert_eq!(
            Page::default().spaced(7.5, "SPACED OUT").text(),
            "SPACED OUT"
        );
        // Numbers and single letters that far apart are not a word.
        assert_eq!(Page::default().spaced(7.5, "12345").text(), "1 2 3 4 5");
        assert_eq!(Page::default().spaced(7.5, "abc").text(), "a b c");
        assert_eq!(Page::default().spaced(9., "abcdef").text(), "a b c d e f");
        let tight = [
            (10., 100., "Words"),
            (36.5, 100., "set"),
            (53., 100., "tight"),
        ];
        assert_eq!(Page::default().draw(&tight).text(), "Words set tight");
        // Signs with the same room around them stay together.
        let signs = [(10., 100., "about"), (35., 100., "."), (41.5, 100., ".")];
        assert_eq!(Page::default().draw(&signs).text(), "about..");
    }

    #[test]
    fn spaces_under_a_letter_are_left_out() {
        let hidden = [(10., 100., "extra "), (35., 100., "ordinary")];
        assert_eq!(Page::default().draw(&hidden).text(), "extraordinary");
        let shown = [(10., 100., "extra "), (40., 100., "ordinary")];
        assert_eq!(Page::default().draw(&shown).text(), "extra ordinary");
    }

    #[test]
    fn small_raised_text_stays_on_its_line() {
        let page = Page::default().sized(12., 10., 100., "x");
        let page = page.sized(7., 16., 93., "10").sized(12., 23., 100., " y");
        assert_eq!(page.text(), "x10 y");
        let next = Page::default().sized(12., 10., 100., "x");
        assert_eq!(next.sized(7., 10., 109., "10").text(), "x\n10");
    }

    #[test]
    fn single_characters_below_each_other() {
        let column = |step: f64, text: &str| {
            let mut page = Page::default();
            for (i, c) in text.chars().enumerate() {
                let y = 100. + step * i as f64;
                page = page.sized(10., 10., y, c.encode_utf8(&mut [0; 4]));
            }
            page.text()
        };
        assert_eq!(column(10., "竖排文字"), "竖排文字");
        assert_eq!(column(14., "是否是"), "是\n否\n是");
        assert_eq!(column(10., "abc"), "a\nb\nc");
        // A paragraph whose first line is short.
        let lines = [(10., 100., "中"), (10., 110., "文字"), (10., 120., "中文")];
        assert_eq!(Page::default().draw(&lines).text(), "中\n文字\n中文");
    }

    #[test]
    fn replacements_take_the_place_of_their_glyphs() {
        let replaced = |drawn: &[(f64, f64, &str)], text: &str| {
            let mut page = Page::default().draw(&[(10., 100., "a ")]);
            let replacement = page.0.begin_replacement(text.to_owned());
            page = page.draw(drawn);
            page.0.end_replacement(replacement);
            page.draw(&[(40., 100., " b")]).output()
        };
        let output = replaced(&[(20., 100., "xyzw")], "ab");
        assert_eq!(output.text, "a ab b");
        assert_eq!(lefts(&output), [10., 15., 20., 30., 40., 45.]);
        // The same text keeps the boxes of its glyphs, and a soft hyphen shows nothing.
        let output = replaced(&[(20., 100., "o k")], "o\u{a0}k");
        assert_eq!(lefts(&output)[2..5], [20., 25., 30.]);
        assert_eq!(replaced(&[(20., 100., " ")], "\u{ad}").text, "a  b");
        // Two lines cannot share one text.
        let lines = [(20., 100., "two"), (10., 112., "lines")];
        assert_eq!(replaced(&lines, "other").text, "a two\nlines\n b");
        assert_eq!(replaced(&[], "nothing").text, "a  b");
    }

    #[test]
    fn replacements_stand_for_glyphs_without_a_character() {
        let drawn = |glyphs: &[(f64, f64)]| {
            let mut page = Page::default();
            page.glyph(10., 300., 100., 500., "");
            let replacement = page.0.begin_replacement("Real".to_owned());
            for (x, y) in glyphs {
                page.glyph(10., *x, *y, 500., "");
            }
            page.0.end_run();
            page.0.end_replacement(replacement);
            page.glyph(10., 300., 100., 500., "");
            page.draw(&[(10., 300., "end")]).output()
        };
        let output = drawn(&[(10., 100.), (15., 100.)]);
        assert_eq!(output.text, "Real\nend");
        assert_eq!(lefts(&output)[..4], [10., 12.5, 15., 17.5]);
        // Two lines cannot share one text, and these have none of their own.
        assert_eq!(drawn(&[(10., 100.), (10., 200.)]).text, "end");
    }

    #[test]
    fn a_replacement_that_never_ends_forgets_each_glyph_once() {
        let mut page = Page::default();
        for y in [100., 200.] {
            let replacement = page.0.begin_replacement("Real".to_owned());
            page.glyph(10., 10., y, 500., "");
            page.glyph(10., 10., y + 50., 500., "");
            page.0.end_run();
            if y == 100. {
                page.0.end_replacement(replacement);
            }
        }
        assert_eq!(page.text(), "");
    }

    #[test]
    fn letters_drawn_twice_do_not_change_the_direction() {
        let page = Page::default().draw(&[(10., 100., "abc בא"), (30., 100., "בא")]);
        assert_eq!(page.text(), "abc אב");
    }

    #[test]
    fn replacements_do_not_bring_back_hidden_text() {
        let clip = Rect::new(0., 0., 20., 800.);
        let mut page = Page::default();
        let replacement = page.0.begin_replacement("Hello".to_owned());
        for (i, c) in "Hello".chars().enumerate() {
            let matrix = Affine::new([0.01, 0., 0., -0.01, 10. + 5. * i as f64, 100.]);
            page.0
                .push(matrix, 500., c.encode_utf8(&mut [0; 4]), clip, false);
        }
        page.0.end_run();
        page.0.end_replacement(replacement);
        let output = page.output();
        assert_eq!(output.text, "He");
        assert_eq!(lefts(&output), [10., 15.]);
    }

    #[test]
    fn leaves_out_what_is_out_of_sight() {
        let mut page = Page::default().draw(&[(10., 100., "in"), (10., 850., "below")]);
        let matrix = Affine::new([0.01, 0., 0., -0.01, 10., 100.]);
        page.0
            .push(matrix, 500., "no", Rect::new(0., 0., 9., 9.), false);
        page.0
            .push(matrix, 500., "no", Rect::new(12., 100., 12., 100.), true);
        page.0.push(matrix, f64::NAN, "no", PAGE, false);
        assert_eq!(page.text(), "in");
    }

    #[test]
    fn json_repeats_equal_numbers() {
        let output = Page::default()
            .draw(&[(10., 100., "a\"b"), (10., 112.3, "c")])
            .output();
        let json: serde_json::Value = serde_json::from_slice(&output.to_json().unwrap()).unwrap();
        assert_eq!(json["text"], "a\"b\nc");
        let boxes = json["boxes"].as_array().unwrap();
        let boxes: Vec<f32> = boxes.iter().map(|v| v.as_f64().unwrap() as f32).collect();
        assert_eq!(boxes, output.boxes);
    }
}
