//! Preserve PDF matrix operations, not composite screen coordinates. Reassociating
//! two transforms on replay changes rounding at glyph and antialiasing boundaries.
use super::{interpret_page, path::paint_path};
use crate::font::{Glyph, GlyphRun, PositionedGlyph};
use crate::x_object::ImageXObject;
use crate::{BlendMode, ClipPath, Context, Device, DrawMode, DrawProps, FillRule, Paint, Path};
use hayro_cmap::WritingMode;
use hayro_syntax::page::Page;
use kurbo::{Affine, BezPath, Rect, Shape as _};

/// The last page rendered with a fixed set of interpreter settings.
/// Unsupported content or a full budget discards the recording, not the draw.
pub struct PageCache<'a> {
    page: &'a Page<'a>,
    attempted: bool,
    list: Option<Box<List<'a>>>,
}

impl<'a> PageCache<'a> {
    /// Start with an empty recording.
    pub fn new(page: &'a Page<'a>) -> Self {
        Self {
            page,
            attempted: false,
            list: None,
        }
    }

    /// Interpret into a fresh context, or replay the page in its new viewport.
    pub fn draw(&mut self, page: &'a Page<'a>, ctx: &mut Context<'a>, device: &mut dyn Device<'a>) {
        if !std::ptr::eq(page, self.page) {
            return interpret_page(page, ctx, device);
        }
        if let Some(list) = &self.list {
            for cmd in &list.commands {
                match cmd {
                    Command::Save => ctx.save_state(),
                    Command::Restore => ctx.restore_state(device),
                    Command::Concat(matrix) => ctx.pre_concat_affine(*matrix),
                    Command::Clip(path, rule) => {
                        ctx.push_clip_path((ctx.ctm() * path.clone()).into(), *rule, device);
                    }
                    Command::Form(bounds) => device.push_boundary(&ClipPath {
                        path: (ctx.ctm() * bounds.to_path(0.1)).into(),
                        fill: FillRule::NonZero,
                    }),
                    Command::EndForm => device.pop_clip(),
                    Command::Image(image) => image.draw(ctx, device),
                    Command::Draw(draw) => {
                        let props = DrawProps {
                            transform: ctx.ctm(),
                            ..draw.props.clone()
                        };
                        match &draw.shape {
                            Shape::Path(path) => paint_path(device, path, props, &draw.mode),
                            Shape::Run(glyphs, writing_mode) => device.draw_glyph_run(
                                &GlyphRun {
                                    glyphs,
                                    writing_mode: *writing_mode,
                                },
                                props,
                                &draw.mode,
                            ),
                        }
                    }
                }
            }
        } else {
            if !self.attempted {
                ctx.recording.0 = Some(Box::default());
                self.attempted = true;
            }
            interpret_page(page, ctx, device);
            self.list = ctx.recording.0.take();
        }
    }
}

#[derive(Default)]
pub(crate) struct Recording<'a>(Option<Box<List<'a>>>);

#[derive(Default)]
struct List<'a> {
    commands: Vec<Command<'a>>,
    bytes: usize,
    has_samples: bool,
}

pub(crate) enum Command<'a> {
    Save,
    Restore,
    Concat(Affine),
    Clip(BezPath, FillRule),
    Form(Rect),
    EndForm,
    Draw(Box<Drawing<'a>>),
    Image(Box<ImageXObject<'a>>),
}

pub(crate) struct Drawing<'a> {
    props: DrawProps<'a>,
    mode: DrawMode,
    shape: Shape<'a>,
}

enum Shape<'a> {
    Path(Path),
    Run(Box<[PositionedGlyph<'a>]>, WritingMode),
}

impl<'a> Recording<'a> {
    pub(crate) fn stop(&mut self) {
        self.0 = None;
    }

    pub(crate) fn add(&mut self, extra: usize, make: impl FnOnce() -> Command<'a>) {
        let Some(list) = &mut self.0 else { return };
        let commands = &mut list.commands;
        list.bytes = list.bytes.saturating_add(extra);
        if commands.len() == commands.capacity() && commands.try_reserve_exact(64).is_err() {
            return self.stop();
        }
        let storage = commands.capacity().saturating_mul(size_of::<Command<'_>>());
        if list.bytes.saturating_add(storage) > 512 << 10 {
            return self.stop();
        }
        commands.push(make());
    }

    pub(crate) fn clip(&mut self, path: &BezPath, rule: FillRule) {
        self.add(size_of_val(path.elements()), || {
            Command::Clip(path.clone(), rule)
        });
    }

    fn draw(
        &mut self,
        props: &DrawProps<'a>,
        mode: &DrawMode,
        bytes: usize,
        shape: impl FnOnce() -> Shape<'a>,
    ) {
        let Paint::Color(color) = &props.paint else {
            return self.stop();
        };
        if props.soft_mask.is_some() || color.components().len() > 4 {
            return self.stop();
        }
        let dashes = match mode {
            DrawMode::Stroke(stroke) => size_of_val(stroke.dash_array.as_slice()),
            _ => 0,
        };
        let extra = bytes
            .saturating_add(dashes)
            .saturating_add(size_of::<Drawing<'_>>());
        self.add(extra, || {
            Command::Draw(Box::new(Drawing {
                shape: shape(),
                mode: mode.clone(),
                props: props.clone(),
            }))
        });
    }

    pub(crate) fn path(&mut self, path: &Path, props: &DrawProps<'a>, mode: &DrawMode) {
        if self.0.is_some() {
            self.draw(props, mode, size_of_val(path.elements()), || {
                Shape::Path(path.clone())
            });
        }
    }

    pub(crate) fn run(&mut self, run: &GlyphRun<'_, 'a>, props: &DrawProps<'a>, mode: &DrawMode) {
        if self.0.is_none() {
            return;
        }
        if run.glyphs.iter().any(|g| matches!(&**g, Glyph::Type3(_))) {
            return self.stop();
        }
        self.draw(props, mode, size_of_val(run.glyphs), || {
            Shape::Run(run.glyphs.into(), run.writing_mode)
        });
    }

    pub(crate) fn image(&mut self, image: &mut ImageXObject<'a>, ctx: &Context<'a>) {
        let Some(list) = &mut self.0 else { return };
        if !image.can_replay()
            || !ctx.ocg_state.is_visible()
            || ctx.paint(super::state::PaintTarget::Fill).alpha != 1.0
            || ctx.compositing().soft_mask.is_some()
            || ctx.compositing().blend_mode != BlendMode::Normal
        {
            return self.stop();
        }
        if !list.has_samples {
            list.has_samples = image.retain_samples();
        }
        self.add(size_of_val(image), || {
            Command::Image(Box::new(image.clone()))
        });
    }
}
