use crate::color::ColorSpace;
use crate::context::Context;
use crate::device::Device;
use crate::interpret::state::PaintTarget;
use crate::pattern::{Pattern, ShadingPattern};
use crate::shading::Shading;
use crate::util::{BezPathExt, Float32Ext, x_y_advances};
use crate::{DrawMode, FillRule, Path, StrokeProps};
use hayro_syntax::object::{Name, dict_or_stream};
use hayro_syntax::page::Resources;
use kurbo::{Affine, BezPath, Cap, Join, PathEl, Point, Rect, Shape};
use std::sync::Arc;

#[derive(Default)]
pub(crate) struct CurrentPath {
    path: Path,
    sub_path_start: Point,
    last_point: Point,
    pending_clip: Option<FillRule>,
}

impl CurrentPath {
    pub(crate) fn path(&self) -> &Path {
        &self.path
    }

    pub(crate) fn move_to(&mut self, p: Point) {
        self.last_point = p;
        self.sub_path_start = p;
        self.path.move_to(p);
    }

    pub(crate) fn line_to(&mut self, p: Point) {
        if self.path.elements().is_empty() {
            return;
        }

        self.last_point = p;
        self.path.line_to(p);
    }

    pub(crate) fn curve_to(&mut self, p1: Point, p2: Point, p3: Point) {
        if self.path.elements().is_empty() {
            return;
        }

        self.last_point = p3;
        self.path.curve_to(p1, p2, p3);
    }

    pub(crate) fn curve_v(&mut self, p2: Point, p3: Point) {
        self.curve_to(self.last_point, p2, p3);
    }

    pub(crate) fn curve_y(&mut self, p1: Point, p3: Point) {
        self.curve_to(p1, p3, p3);
    }

    pub(crate) fn rect(&mut self, x: f64, y: f64, width: f64, height: f64) {
        let rect = Rect::new(x, y, x + width, y + height);
        self.path.extend(rect.path_elements(0.1));

        let p = Point::new(x, y);
        self.last_point = p;
        self.sub_path_start = p;
    }

    pub(crate) fn close(&mut self) {
        // Avoids artifacts (issue 157), though it causes odd lines in pdftc_900k_0907.
        if !matches!(self.path.elements().last(), None | Some(PathEl::ClosePath)) {
            self.path.close_path();
            self.last_point = self.sub_path_start;
        }
    }

    pub(crate) fn set_clip(&mut self, fill_rule: FillRule) {
        self.pending_clip = Some(fill_rule);
    }

    pub(crate) fn take_clip(&mut self) -> Option<FillRule> {
        self.pending_clip.take()
    }

    pub(crate) fn clear(&mut self) {
        self.path.truncate(0);
    }

    pub(crate) fn reset(&mut self) {
        self.clear();
        self.pending_clip = None;
    }
}

pub(crate) fn fill_path<'a>(
    context: &mut Context<'a>,
    device: &mut dyn Device<'a>,
    fill_rule: FillRule,
) {
    fill_path_impl(context, device, fill_rule, None);
    end_path(context, device);
}

pub(crate) fn stroke_path<'a>(context: &mut Context<'a>, device: &mut dyn Device<'a>) {
    stroke_path_impl(context, device);
    end_path(context, device);
}

pub(crate) fn fill_stroke_path<'a>(
    context: &mut Context<'a>,
    device: &mut dyn Device<'a>,
    fill_rule: FillRule,
) {
    fill_path_impl(context, device, fill_rule, None);
    stroke_path_impl(context, device);
    end_path(context, device);
}

pub(crate) fn end_path<'a>(context: &mut Context<'a>, device: &mut dyn Device<'a>) {
    if let Some(clip) = context.path.take_clip()
        && !context.path.path().elements().is_empty()
    {
        context.recording.clip(context.path.path(), clip);
        let clip_path = context.ctm() * &**context.path.path();
        context.push_clip_path(clip_path.into(), clip, device);
    }

    context.path.clear();
}

pub(crate) fn draw_shading<'a>(
    context: &mut Context<'a>,
    device: &mut dyn Device<'a>,
    resources: &Resources<'a>,
    name: &Name<'_>,
) {
    if !context.ocg_state.is_visible() || context.is_uncolored {
        return;
    }

    context.recording.stop();
    let Some(mut shading) = resources.get_shading(name).and_then(|o| {
        let (dict, stream) = dict_or_stream(&o)?;
        Shading::new(dict, stream, &context.interpreter_cache.object_cache)
    }) else {
        return;
    };

    shading.background = None;

    let mut bbox = context.bbox();
    if let Some(bounds) = shading.mesh_bounds {
        // Snapped outwards so the sampled texture stays aligned with device pixels.
        let bounds = context.ctm().transform_rect_bbox(bounds);
        bbox = bbox.intersect(bounds.expand().inflate(1.0, 1.0));
    }

    let transfer_function = context.compositing().transfer_function.clone();

    let mut pattern = Pattern::Shading(ShadingPattern {
        shading: Arc::new(shading),
        matrix: Affine::IDENTITY,
        opacity: 1.0,
        transfer_function,
    });
    pattern.pre_concat_transform(context.ctm());

    context.save_state();
    let paint = context.paint_mut(PaintTarget::Fill);
    paint.pattern = Some(pattern);
    paint.color_space = ColorSpace::pattern();

    let inverted_bbox = (context.ctm().inverse() * bbox.to_path(0.1)).into();
    fill_path_impl(context, device, FillRule::NonZero, Some(&inverted_bbox));

    context.restore_state(device);
}

fn fill_path_impl<'a>(
    context: &mut Context<'a>,
    device: &mut dyn Device<'a>,
    fill_rule: FillRule,
    path: Option<&Path>,
) {
    if !context.ocg_state.is_visible() {
        return;
    }

    let props = context.draw_props(PaintTarget::Fill);
    let path = path.unwrap_or(context.path.path());

    let mode = DrawMode::Fill(fill_rule);
    context.recording.path(path, &props, &mode);
    paint_path(device, path, props, &mode);
}

pub(super) fn paint_path<'a>(
    device: &mut dyn Device<'a>,
    path: &Path,
    props: crate::DrawProps<'a>,
    mode: &DrawMode,
) {
    if matches!(mode, DrawMode::Fill(_))
        && !device.defers_hairlines()
        && let Some((bbox, line_width)) = fill_hairline(path, &props.transform)
    {
        let mut line = BezPath::new();
        line.move_to((bbox.x0, bbox.y0));
        line.line_to((bbox.x1, bbox.y1));
        let stroke = StrokeProps {
            line_width,
            line_join: Join::Bevel,
            line_cap: Cap::Butt,
            ..Default::default()
        };
        device.draw_path(&line.into(), props, &DrawMode::Stroke(stroke));
    } else {
        device.draw_path(path, props, mode);
    }
}

/// Bounds and stroke width for a fill that collapses to a hairline in device space.
pub fn fill_hairline(path: &BezPath, transform: &Affine) -> Option<(Rect, f32)> {
    let bbox = path.fast_bounding_box();
    let (x, y) = x_y_advances(transform);
    let (sx, sy) = (x.length(), y.length());
    if ((bbox.width() * sx) as f32).is_nearly_zero()
        || ((bbox.height() * sy) as f32).is_nearly_zero()
    {
        let scale = sx.max(sy) as f32;
        Some((bbox, if scale > 0.0 { 1.0 / scale } else { 0.001 }))
    } else {
        None
    }
}

fn stroke_path_impl<'a>(context: &mut Context<'a>, device: &mut dyn Device<'a>) {
    if !context.ocg_state.is_visible() {
        return;
    }

    let stroke_props = context.stroke_props().clone();
    let props = context.draw_props(PaintTarget::Stroke);

    let mode = DrawMode::Stroke(stroke_props);
    context.recording.path(context.path.path(), &props, &mode);
    device.draw_path(context.path.path(), props, &mode);
}
