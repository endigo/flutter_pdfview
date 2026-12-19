//! Bound expensive work before handing page contents to the interpreter.
use std::collections::HashSet;
use std::sync::{Mutex, PoisonError};

use hayro::hayro_syntax::{
    Filter, Pdf,
    content::UntypedIter,
    object::{Array, Dict, Name, Object, ObjectIdentifier, Rect, Stream},
    page::{Page, Resources},
};
use hayro::kurbo::Affine;
use miniz_oxide::inflate::{decompress_to_vec_with_limit, decompress_to_vec_zlib_with_limit};

use crate::ERR_INVALID;

pub(super) fn document(pdf: &Pdf) -> Result<(), i32> {
    // Hayro visits page references iteratively and skips repeated object ids.
    // Check the actual intersection before its zero-area A4 fallback.
    if !(1..=100_000).contains(&pdf.pages().len()) {
        return Err(ERR_INVALID);
    }
    for p in pdf.pages().iter() {
        for key in [b"MediaBox".as_slice(), b"CropBox"] {
            if p.raw().contains_key(key) && p.raw().get::<Rect>(key).is_none() {
                return Err(ERR_INVALID);
            }
        }
        let r = p.intersected_crop_box();
        if ![r.x0, r.y0, r.x1, r.y1]
            .iter()
            .all(|v| v.abs() <= 10_000_000.)
            || ![r.width(), r.height()]
                .iter()
                .all(|v| (0.001..=1_000_000.).contains(v))
        {
            return Err(ERR_INVALID);
        }
    }
    Ok(())
}

const MAX_CONTENT: usize = 16 << 20;

// Hayro concatenates /Contents without a limit. Account for repeated references
// and check DEFLATE expansion before asking it to allocate the page stream.
fn stream_size(stream: &Stream<'_>, limit: usize) -> Result<usize, i32> {
    let raw = stream.raw_data();
    if raw.len() > limit {
        return Err(ERR_INVALID);
    }
    let filters = stream.filters();
    match filters.as_slice() {
        [] => Ok(raw.len()),
        [Filter::FlateDecode] => {
            let bytes = if raw.len() >= 2
                && raw[0] & 15 == 8
                && u16::from_be_bytes([raw[0], raw[1]]).is_multiple_of(31)
                && raw[1] & 32 == 0
            {
                decompress_to_vec_zlib_with_limit(&raw, limit)
            } else {
                decompress_to_vec_with_limit(&raw, limit)
            };
            bytes.map(|b| b.len()).map_err(|_| ERR_INVALID)
        }
        _ if filters.len() > 4
            || filters
                .iter()
                .filter(|f| {
                    matches!(
                        f,
                        Filter::FlateDecode | Filter::LzwDecode | Filter::RunLengthDecode
                    )
                })
                .count()
                > 1 =>
        {
            Err(ERR_INVALID)
        }
        _ => stream
            .decoded_data()
            .ok()
            .filter(|b| b.len() <= limit)
            .map(|b| b.len())
            .ok_or(ERR_INVALID),
    }
}

pub(super) fn content(page: &Page<'_>, content_left: &Mutex<usize>) -> Result<(), i32> {
    let size = match page.raw().get::<Object<'_>>(b"Contents") {
        Some(Object::Stream(s)) => stream_size(&s, MAX_CONTENT)?,
        Some(Object::Array(a)) => {
            let mut left = MAX_CONTENT;
            for (i, s) in a.filter_iter::<Stream<'_>>().enumerate() {
                if i >= 4096 {
                    return Err(ERR_INVALID);
                }
                left = left
                    .checked_sub(stream_size(&s, left)? + 1)
                    .ok_or(ERR_INVALID)?;
            }
            MAX_CONTENT - left
        }
        _ => 0,
    };
    // Page::page_stream retains its bytes until the PDF is dropped.
    {
        let mut left = content_left.lock().unwrap_or_else(PoisonError::into_inner);
        *left = left.checked_sub(size).ok_or(ERR_INVALID)?;
    }
    let mut budget = Budget {
        bytes: MAX_CONTENT,
        operations: 500_000,
        glyph_bytes: 500_000,
        image_pixels: 64_000_000,
        images: HashSet::new(),
        forms: Vec::new(),
    };
    budget.check(
        page.page_stream().unwrap_or_default(),
        page.resources(),
        Affine::IDENTITY,
    )?;
    if let Some(annots) = page.raw().get::<Array<'_>>(b"Annots") {
        if annots.raw_iter().take(16_385).count() > 16_384 {
            return Err(ERR_INVALID);
        }
        for annot in annots.filter_iter::<Dict<'_>>() {
            let Some(ap) = annot.get::<Dict<'_>>(b"AP") else {
                continue;
            };
            let normal = match ap.get::<Object<'_>>(b"N") {
                Some(Object::Stream(s)) => Some(s),
                Some(Object::Dict(states)) => annot
                    .get::<Name<'_>>(b"AS")
                    .and_then(|name| states.get(name))
                    .or_else(|| states.get(b"Off")),
                _ => None,
            };
            if let Some(stream) = normal {
                budget.form(&stream, page.resources(), Affine::IDENTITY)?;
            }
        }
    }
    Ok(())
}

struct Budget {
    bytes: usize,
    images: HashSet<ObjectIdentifier>,
    image_pixels: u32,
    operations: usize,
    glyph_bytes: usize,
    forms: Vec<ObjectIdentifier>,
}

impl Budget {
    fn check(
        &mut self,
        data: &[u8],
        resources: &Resources<'_>,
        mut transform: Affine,
    ) -> Result<(), i32> {
        self.bytes = self.bytes.checked_sub(data.len()).ok_or(ERR_INVALID)?;
        let mut stack = Vec::new();
        check_transform(transform)?;
        let mut ops = UntypedIter::new(data);
        while let Some(op) = ops.next() {
            self.operations = self.operations.checked_sub(1).ok_or(ERR_INVALID)?;
            match &**op.operator {
                b"q" => {
                    stack.push(transform);
                    if stack.len() > 256 {
                        return Err(ERR_INVALID);
                    }
                }
                b"Q" => transform = stack.pop().unwrap_or(transform),
                b"cm" => {
                    let mut values = op.operands().filter_map(|o| match o {
                        Object::Number(n) => Some(n.as_f64()),
                        _ => None,
                    });
                    let mut coefficients = [0.; 6];
                    for c in &mut coefficients {
                        *c = values.next().ok_or(ERR_INVALID)?;
                    }
                    transform *= Affine::new(coefficients);
                    check_transform(transform)?;
                }
                b"NaN" | b"Inf" | b"Infinity" => return Err(ERR_INVALID),
                _ => {}
            }
            for operand in op.operands() {
                match operand {
                    Object::Number(n) if !(-1e8..=1e8).contains(&n.as_f64()) => {
                        return Err(ERR_INVALID);
                    }
                    Object::String(s) => {
                        self.glyph_bytes =
                            self.glyph_bytes.checked_sub(s.len()).ok_or(ERR_INVALID)?
                    }
                    Object::Array(a) if &**op.operator == b"TJ" => {
                        self.glyph_bytes = self
                            .glyph_bytes
                            .checked_sub(a.data().len())
                            .ok_or(ERR_INVALID)?;
                    }
                    Object::Name(name) if &**op.operator == b"Do" => {
                        if let Some(stream) = resources.get_x_object(name) {
                            match stream.dict().get::<Name<'_>>(b"Subtype").as_deref() {
                                Some(b"Image") => self.image(&stream)?,
                                Some(b"Form") => self.form(&stream, resources, transform)?,
                                _ => {}
                            }
                        }
                    }
                    Object::Stream(s) => self.image(s)?,
                    _ => {}
                }
            }
        }
        Ok(())
    }

    fn form(
        &mut self,
        stream: &Stream<'_>,
        resources: &Resources<'_>,
        mut transform: Affine,
    ) -> Result<(), i32> {
        // Charge each invocation, including shared subtrees.
        if self.forms.len() >= 16 || self.forms.contains(&stream.obj_id()) {
            return Err(ERR_INVALID);
        }
        let d = stream.dict();
        if let Some(matrix) = d.get::<[f64; 6]>(b"Matrix") {
            transform *= Affine::new(matrix);
        }
        stream_size(stream, self.bytes)?;
        let data = stream.decoded_data().map_err(|_| ERR_INVALID)?;
        let local = d.get(b"Resources").map(Resources::new);
        self.forms.push(stream.obj_id());
        self.check(&data, local.as_ref().unwrap_or(resources), transform)?;
        self.forms.pop();
        Ok(())
    }

    fn image(&mut self, stream: &Stream<'_>) -> Result<(), i32> {
        let d = stream.dict();
        if let Some(id) = d.obj_id()
            && !self.images.insert(id)
        {
            return Ok(());
        }
        let w = d.get::<u32>(b"W").or_else(|| d.get(b"Width")).unwrap_or(0);
        let h = d.get::<u32>(b"H").or_else(|| d.get(b"Height")).unwrap_or(0);
        if !(1..=65535).contains(&w) || !(1..=65535).contains(&h) {
            return Err(ERR_INVALID);
        }
        self.image_pixels = self.image_pixels.checked_sub(w * h).ok_or(ERR_INVALID)?;
        let filters = stream.filters();
        if filters.as_slice() == [Filter::FlateDecode] {
            stream_size(stream, 128 << 20)?;
        } else if filters.len() > 4
            || filters
                .iter()
                .filter(|f| **f == Filter::FlateDecode)
                .count()
                > 1
        {
            return Err(ERR_INVALID);
        }
        Ok(())
    }
}

fn check_transform(transform: Affine) -> Result<(), i32> {
    if transform.as_coeffs().iter().all(|v| v.abs() <= 1e8) {
        Ok(())
    } else {
        Err(ERR_INVALID)
    }
}
