//! What generated text needs beyond one glyph per character, without a shaping engine:
//! Arabic letters take their joined forms from the presentation forms blocks, and lines
//! that mix directions are reordered with a simplified Unicode bidirectional algorithm.

/// A character to draw, with the characters it stands for when a font lacks it.
#[derive(Clone, Copy, Debug, PartialEq)]
pub(super) struct Unit {
    pub(super) shown: char,
    pub(super) plain: [Option<char>; 2],
}

impl Unit {
    fn same(c: char) -> Self {
        Self {
            shown: c,
            plain: [Some(c), None],
        }
    }
}

#[derive(Clone, Copy, PartialEq)]
enum Joining {
    None,
    Right,
    Dual,
    Causing,
}

/// Forms of a joining letter: isolated, final, initial, medial; right-joining letters
/// have only the first two.
struct Forms {
    letter: char,
    joining: Joining,
    first: u32,
}

const fn dual(letter: char, first: u32) -> Forms {
    Forms {
        letter,
        joining: Joining::Dual,
        first,
    }
}

const fn right(letter: char, first: u32) -> Forms {
    Forms {
        letter,
        joining: Joining::Right,
        first,
    }
}

const ARABIC_FORMS: [Forms; 43] = [
    right('\u{622}', 0xFE81),
    right('\u{623}', 0xFE83),
    right('\u{624}', 0xFE85),
    right('\u{625}', 0xFE87),
    dual('\u{626}', 0xFE89),
    right('\u{627}', 0xFE8D),
    dual('\u{628}', 0xFE8F),
    right('\u{629}', 0xFE93),
    dual('\u{62A}', 0xFE95),
    dual('\u{62B}', 0xFE99),
    dual('\u{62C}', 0xFE9D),
    dual('\u{62D}', 0xFEA1),
    dual('\u{62E}', 0xFEA5),
    right('\u{62F}', 0xFEA9),
    right('\u{630}', 0xFEAB),
    right('\u{631}', 0xFEAD),
    right('\u{632}', 0xFEAF),
    dual('\u{633}', 0xFEB1),
    dual('\u{634}', 0xFEB5),
    dual('\u{635}', 0xFEB9),
    dual('\u{636}', 0xFEBD),
    dual('\u{637}', 0xFEC1),
    dual('\u{638}', 0xFEC5),
    dual('\u{639}', 0xFEC9),
    dual('\u{63A}', 0xFECD),
    dual('\u{641}', 0xFED1),
    dual('\u{642}', 0xFED5),
    dual('\u{643}', 0xFED9),
    dual('\u{644}', 0xFEDD),
    dual('\u{645}', 0xFEE1),
    dual('\u{646}', 0xFEE5),
    dual('\u{647}', 0xFEE9),
    right('\u{648}', 0xFEED),
    right('\u{649}', 0xFEEF),
    dual('\u{64A}', 0xFEF1),
    dual('\u{67E}', 0xFB56),
    dual('\u{686}', 0xFB7A),
    right('\u{698}', 0xFB8A),
    dual('\u{6A9}', 0xFB8E),
    dual('\u{6AF}', 0xFB92),
    dual('\u{6CC}', 0xFBFC),
    Forms {
        letter: '\u{640}',
        joining: Joining::Causing,
        first: 0x640,
    },
    Forms {
        letter: '\u{621}',
        joining: Joining::None,
        first: 0xFE80,
    },
];

const LAM: char = '\u{644}';
/// Alef variants and the isolated form of their ligature with lam.
const LAM_ALEF: [(char, u32); 4] = [
    ('\u{622}', 0xFEF5),
    ('\u{623}', 0xFEF7),
    ('\u{625}', 0xFEF9),
    ('\u{627}', 0xFEFB),
];

fn forms(c: char) -> Option<&'static Forms> {
    ARABIC_FORMS.iter().find(|f| f.letter == c)
}

fn is_transparent(c: char) -> bool {
    matches!(u32::from(c), 0x610..=0x61A | 0x64B..=0x65F | 0x670 | 0x6D6..=0x6DC | 0x6DF..=0x6E4 | 0x6E7 | 0x6E8 | 0x6EA..=0x6ED)
}

fn joins_forward(c: char) -> bool {
    forms(c).is_some_and(|f| matches!(f.joining, Joining::Dual | Joining::Causing))
}

fn joins_backward(c: char) -> bool {
    forms(c).is_some_and(|f| f.joining != Joining::None)
}

/// Replaces Arabic letters with the forms that join them to their neighbours.
pub(super) fn shape(chars: &[char]) -> Vec<Unit> {
    let neighbour = |from: usize, step: isize| {
        let mut i = from as isize + step;
        while i >= 0 && (i as usize) < chars.len() {
            let c = chars[i as usize];
            if !is_transparent(c) {
                return Some(c);
            }
            i += step;
        }
        None
    };
    let mut units = Vec::with_capacity(chars.len());
    let mut i = 0;
    while i < chars.len() {
        let c = chars[i];
        let Some(letter) = forms(c).filter(|f| f.joining != Joining::Causing) else {
            units.push(Unit::same(c));
            i += 1;
            continue;
        };
        let after_joiner = neighbour(i, -1).is_some_and(joins_forward) && joins_backward(c);
        if c == LAM
            && let Some(&next) = chars.get(i + 1)
            && let Some(&(_, isolated)) = LAM_ALEF.iter().find(|(alef, _)| *alef == next)
        {
            let form = isolated + u32::from(after_joiner);
            units.push(Unit {
                shown: char::from_u32(form).unwrap_or(c),
                plain: [Some(c), Some(next)],
            });
            i += 2;
            continue;
        }
        let before_joiner =
            letter.joining == Joining::Dual && neighbour(i, 1).is_some_and(joins_backward);
        let offset = match (after_joiner, before_joiner) {
            (false, false) => 0,
            (true, false) => 1,
            (false, true) => 2,
            (true, true) => 3,
        };
        units.push(Unit {
            shown: char::from_u32(letter.first + offset).unwrap_or(c),
            plain: [Some(c), None],
        });
        i += 1;
    }
    units
}

/// The direction class that the reordering needs of a character.
#[derive(Clone, Copy, PartialEq, Debug)]
pub(super) enum Direction {
    Left,
    Right,
    EuropeanNumber,
    ArabicNumber,
    Separator,
    Neutral,
}

pub(super) fn direction(c: char) -> Direction {
    match u32::from(c) {
        0x30..=0x39 | 0x6F0..=0x6F9 => Direction::EuropeanNumber,
        0x660..=0x669 => Direction::ArabicNumber,
        0x2C | 0x2E | 0x66B | 0x66C => Direction::Separator,
        0x590..=0x8FF | 0xFB1D..=0xFDFF | 0xFE70..=0xFEFF => Direction::Right,
        _ if c.is_alphabetic() => Direction::Left,
        _ => Direction::Neutral,
    }
}

/// Whether a paragraph's first strong character is right-to-left.
pub(super) fn is_right_to_left(directions: impl IntoIterator<Item = Direction>) -> bool {
    directions
        .into_iter()
        .find(|d| matches!(d, Direction::Left | Direction::Right))
        == Some(Direction::Right)
}

/// Embedding levels by a simplified Unicode bidirectional algorithm: numbers after
/// left-to-right text join it, neutrals take the direction of the text around them, or
/// else the paragraph's.
pub(super) fn levels(directions: &[Direction], right_to_left: bool) -> Vec<u8> {
    let mut resolved = directions.to_vec();
    for (i, window) in directions.windows(3).enumerate() {
        if let [
            number @ (Direction::EuropeanNumber | Direction::ArabicNumber),
            Direction::Separator,
            next,
        ] = window
            && number == next
        {
            resolved[i + 1] = *number;
        }
    }
    let mut last_strong = if right_to_left {
        Direction::Right
    } else {
        Direction::Left
    };
    for direction in &mut resolved {
        match *direction {
            Direction::Left | Direction::Right => last_strong = *direction,
            Direction::EuropeanNumber if last_strong == Direction::Left => {
                *direction = Direction::Left;
            }
            _ => {}
        }
    }
    let side = |d: Direction| match d {
        Direction::Left => Some(false),
        Direction::Neutral | Direction::Separator => None,
        _ => Some(true),
    };
    let mut previous = None;
    let mut next = resolved.iter().copied().filter_map(side).peekable();
    (0..resolved.len())
        .map(|i| {
            let rtl = if let Some(direction) = side(resolved[i]) {
                previous = Some(direction);
                next.next();
                direction
            } else {
                match (previous, next.peek()) {
                    (Some(a), Some(b)) if a == *b => a,
                    _ => right_to_left,
                }
            };
            let number = matches!(
                resolved[i],
                Direction::EuropeanNumber | Direction::ArabicNumber
            );
            match (right_to_left, rtl, number) {
                (_, _, true) => 2,
                (false, false, _) => 0,
                (_, true, _) => 1,
                (true, false, _) => 2,
            }
        })
        .collect()
}

/// The order in which to draw items with these levels, left to right.
pub(super) fn visual_order(levels: &[u8]) -> Vec<usize> {
    let mut order: Vec<usize> = (0..levels.len()).collect();
    let highest = levels.iter().copied().max().unwrap_or(0);
    for level in (1..=highest).rev() {
        let mut i = 0;
        while i < order.len() {
            if levels[order[i]] < level {
                i += 1;
                continue;
            }
            let start = i;
            while i < order.len() && levels[order[i]] >= level {
                i += 1;
            }
            order[start..i].reverse();
        }
    }
    order
}

const MIRRORED: [(char, char); 8] = [
    ('(', ')'),
    ('[', ']'),
    ('{', '}'),
    ('<', '>'),
    ('\u{AB}', '\u{BB}'),
    ('\u{2039}', '\u{203A}'),
    ('\u{2018}', '\u{2019}'),
    ('\u{201C}', '\u{201D}'),
];

/// The character that mirrors `c` in right-to-left text.
pub(super) fn mirror(c: char) -> Option<char> {
    MIRRORED.iter().find_map(|&(open, close)| {
        if c == open {
            Some(close)
        } else if c == close {
            Some(open)
        } else {
            None
        }
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn shown(text: &str) -> String {
        shape(&text.chars().collect::<Vec<_>>())
            .into_iter()
            .map(|u| u.shown)
            .collect()
    }

    #[test]
    fn joins_arabic_letters() {
        assert_eq!(
            shown("\u{633}\u{644}\u{627}\u{645}"),
            "\u{FEB3}\u{FEFC}\u{FEE1}"
        );
        assert_eq!(shown("\u{628}"), "\u{FE8F}");
        assert_eq!(shown("\u{628}\u{628}\u{628}"), "\u{FE91}\u{FE92}\u{FE90}");
        assert_eq!(shown("\u{62F}\u{628}"), "\u{FEA9}\u{FE8F}");
        assert_eq!(shown("a b"), "a b");
    }

    #[test]
    fn keeps_what_a_ligature_stands_for() {
        let units = shape(&['\u{644}', '\u{627}']);
        assert_eq!(units.len(), 1);
        assert_eq!(units[0].plain, [Some('\u{644}'), Some('\u{627}')]);
    }

    fn reorder(text: &str) -> String {
        let chars: Vec<char> = text.chars().collect();
        let directions: Vec<Direction> = chars.iter().map(|&c| direction(c)).collect();
        let rtl = is_right_to_left(directions.iter().copied());
        visual_order(&levels(&directions, rtl))
            .into_iter()
            .map(|i| chars[i])
            .collect()
    }

    #[test]
    fn reorders_mixed_directions() {
        assert_eq!(reorder("abc"), "abc");
        assert_eq!(reorder("אב 12.34"), "12.34 בא");
        assert_eq!(reorder("אב 1,234.56"), "1,234.56 בא");
        assert_eq!(reorder("אב ١٢٫٣٤"), "١٢٫٣٤ בא");
        assert_eq!(reorder("\u{5D0}\u{5D1}\u{5D2}"), "\u{5D2}\u{5D1}\u{5D0}");
        assert_eq!(reorder("ab \u{5D0}\u{5D1} cd"), "ab \u{5D1}\u{5D0} cd");
        assert_eq!(
            reorder("\u{5D0}\u{5D1} 12 \u{5D2}"),
            "\u{5D2} 12 \u{5D1}\u{5D0}"
        );
        assert_eq!(reorder("\u{5D0} abc \u{5D1}"), "\u{5D1} abc \u{5D0}");
        assert_eq!(
            reorder("Invoice 42 / \u{631}\u{642}\u{645} \u{664}\u{662}"),
            "Invoice 42 / \u{664}\u{662} \u{645}\u{642}\u{631}"
        );
    }
}
