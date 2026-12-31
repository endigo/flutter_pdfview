//! Glyphs for characters that the substitute of a font lacks.

use crate::program::FontProgram;
use crate::query::{CharacterQuery, FontQuery};
use crate::util::Memo;
use crate::{FontData, FontResolverFn, GlyphId, StandardFont};
use std::cell::RefCell;
use std::fmt::{Debug, Formatter};
use std::rc::Rc;
use std::sync::Arc;

/// Bits of a glyph ID that hold the ID within a face. Those above hold the face.
const FACE_SHIFT: u32 = 16;

#[derive(Default)]
pub(crate) struct Faces {
    loaded: RefCell<Vec<Face>>,
    glyphs: Memo<CharacterQuery, GlyphId>,
}

struct Face {
    data: FontData,
    index: u32,
    program: FontProgram,
}

/// Finds a face for each missing character of a font.
#[derive(Clone)]
pub(crate) struct StandIns {
    font_resolver: FontResolverFn,
    faces: Rc<Faces>,
    is_serif: bool,
    is_fixed_pitch: bool,
}

impl StandIns {
    pub(crate) fn new(
        font_resolver: FontResolverFn,
        faces: Rc<Faces>,
        is_serif: bool,
        is_fixed_pitch: bool,
    ) -> Self {
        Self {
            font_resolver,
            faces,
            is_serif,
            is_fixed_pitch,
        }
    }

    /// Return an ID that only [`Self::resolve`] understands.
    pub(crate) fn glyph(&self, character: char) -> Option<GlyphId> {
        if character.is_whitespace() || character.is_control() {
            return None;
        }

        let query = CharacterQuery {
            character,
            is_serif: self.is_serif,
            is_fixed_pitch: self.is_fixed_pitch,
        };

        self.faces.glyphs.get_or_insert_with(query, || {
            let (data, index) = (self.font_resolver)(&FontQuery::Character(query))?;
            let face = self.faces.load(data, index)?;
            let glyph = self.faces.loaded.borrow()[face]
                .program
                .cmap_glyph(character)?;
            let glyph = u16::try_from(glyph.to_u32()).ok()?;
            let face = u16::try_from(face + 1).ok()?;

            Some(GlyphId::new(
                u32::from(face) << FACE_SHIFT | u32::from(glyph),
            ))
        })
    }

    pub(crate) fn resolve(&self, glyph: GlyphId) -> Option<(FontProgram, GlyphId)> {
        let face = (glyph.to_u32() >> FACE_SHIFT).checked_sub(1)?;
        let loaded = self.faces.loaded.borrow();
        let id = glyph.to_u32() & ((1 << FACE_SHIFT) - 1);

        Some((loaded.get(face as usize)?.program.clone(), GlyphId::new(id)))
    }
}

impl Debug for StandIns {
    fn fmt(&self, f: &mut Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("StandIns").finish_non_exhaustive()
    }
}

impl Faces {
    pub(crate) fn programs(&self) -> Vec<FontProgram> {
        let loaded = self.loaded.borrow();

        loaded.iter().map(|face| face.program.clone()).collect()
    }

    pub(crate) fn load(&self, data: FontData, index: u32) -> Option<usize> {
        let known = self
            .loaded
            .borrow()
            .iter()
            .position(|face| Arc::ptr_eq(&face.data, &data) && face.index == index);

        known.or_else(|| {
            let program = FontProgram::new(data.clone(), index)?;
            let mut loaded = self.loaded.borrow_mut();
            loaded.push(Face {
                data,
                index,
                program,
            });
            Some(loaded.len() - 1)
        })
    }
}

impl StandardFont {
    pub(crate) fn is_serif(self) -> bool {
        matches!(
            self,
            Self::TimesRoman | Self::TimesBold | Self::TimesItalic | Self::TimesBoldItalic
        )
    }

    pub(crate) fn is_fixed_pitch(self) -> bool {
        matches!(
            self,
            Self::Courier | Self::CourierBold | Self::CourierOblique | Self::CourierBoldOblique
        )
    }
}
