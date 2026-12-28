//! Appearances of form field widgets (PDF 1.7 §12.7.3.3, §12.7.4).

use std::collections::HashSet;

use hayro::hayro_syntax::object::{self, Array, Dict, Name, Object};
use hayro::kurbo::Point;

use super::content::{Color, Content, WHITE};
use super::text::{DefaultAppearance, FontSource, decode_text};
use super::typeset::{self, Cluster, FontLibrary, Mark, Typesetter};
use super::{Appearance, AppearanceStream, Normal};

const MAX_ANCESTORS: usize = 32;
/// Lines of a list box or multiline field past this many are not drawn.
const MAX_LINES: usize = 500;
const MAX_COMB_CELLS: usize = 500;

const MULTILINE: u32 = 1 << 12;
const PASSWORD: u32 = 1 << 13;
const RADIO: u32 = 1 << 15;
const PUSHBUTTON: u32 = 1 << 16;
const COMBO: u32 = 1 << 17;
const FILE_SELECT: u32 = 1 << 20;
const COMB: u32 = 1 << 24;

/// Leading of multiline text and list items, relative to the font size.
const LINE_SPACING: f32 = 1.15;
/// Font size of automatically sized multiline text and list boxes before shrinking.
const DEFAULT_SIZE: f32 = 12.;
const SELECTION: Color = Color::Rgb([0.6, 0.757, 0.855]);

/// The document-wide form settings.
pub(super) struct AcroForm<'a> {
    need_appearances: bool,
    default_appearance: Option<Vec<u8>>,
    quadding: i64,
    pub(super) fonts: Option<Dict<'a>>,
    pub(super) library: FontLibrary<'a>,
}

impl<'a> AcroForm<'a> {
    pub(super) fn new(catalog: &Dict<'a>) -> Self {
        let form = catalog.get::<Dict<'_>>(b"AcroForm").unwrap_or_default();
        Self {
            need_appearances: form.get::<bool>(b"NeedAppearances").unwrap_or(false),
            default_appearance: form
                .get::<object::String<'_>>(b"DA")
                .filter(|s| s.as_bytes().len() <= 65536)
                .map(|s| s.as_bytes().to_vec()),
            quadding: form.get::<i64>(b"Q").unwrap_or(0),
            fonts: form
                .get::<Dict<'_>>(b"DR")
                .and_then(|resources| resources.get::<Dict<'_>>(b"Font")),
            library: FontLibrary::default(),
        }
    }

    pub(super) fn default_appearance(&self, own: Option<&[u8]>) -> DefaultAppearance {
        DefaultAppearance::parse(own.or(self.default_appearance.as_deref()).unwrap_or(b""))
    }
}

/// A widget and the fields above it, from which it inherits attributes.
struct Field<'a> {
    chain: Vec<Dict<'a>>,
}

impl<'a> Field<'a> {
    fn new(widget: &Dict<'a>) -> Self {
        let mut chain = vec![widget.clone()];
        while chain.len() <= MAX_ANCESTORS {
            let Some(parent) = chain.last().and_then(|d| d.get::<Dict<'_>>(b"Parent")) else {
                break;
            };
            if chain
                .iter()
                .any(|d| d.data().as_ptr() == parent.data().as_ptr())
            {
                break;
            }
            chain.push(parent);
        }
        Self { chain }
    }

    fn widget(&self) -> &Dict<'a> {
        &self.chain[0]
    }

    fn get<T: TryFrom<Object<'a>>>(&self, key: &[u8]) -> Option<T> {
        self.chain
            .iter()
            .find_map(|d| T::try_from(d.get::<Object<'a>>(key)?).ok())
    }

    fn flags(&self) -> u32 {
        self.get::<u32>(b"Ff").unwrap_or(0)
    }

    fn default_appearance(&self, form: &AcroForm<'_>) -> DefaultAppearance {
        let own = self.get::<object::String<'_>>(b"DA");
        form.default_appearance(own.as_ref().map(|s| s.as_bytes()))
    }

    fn quadding(&self, form: &AcroForm<'_>) -> i64 {
        self.get::<i64>(b"Q").unwrap_or(form.quadding)
    }
}

pub(super) fn appearance(widget: &Dict<'_>, form: &AcroForm<'_>) -> Option<Appearance> {
    let field = Field::new(widget);
    let kind = field.get::<Name<'_>>(b"FT")?;
    let has_normal = super::has_normal_appearance(widget);
    let stale = !has_normal || form.need_appearances;
    match &*kind {
        b"Tx" if stale => text_field(&field, form, &Look::new(widget)?).map(single),
        b"Ch" if stale => choice_field(&field, form, &Look::new(widget)?).map(single),
        b"Btn" if !has_normal => button(&field, form, &Look::new(widget)?),
        _ => None,
    }
}

fn single(stream: AppearanceStream) -> Appearance {
    Appearance {
        normal: Normal::Single(stream),
        state: None,
    }
}

#[derive(Clone, Copy, PartialEq)]
pub(super) enum BorderStyle {
    Solid,
    Dashed,
    Beveled,
    Inset,
    Underline,
}

struct Border {
    width: f64,
    style: BorderStyle,
    dash: Vec<f32>,
    color: Color,
}

/// What the widget's own dictionary says about its box.
struct Look {
    width: f64,
    height: f64,
    matrix: Option<[f64; 6]>,
    border: Option<Border>,
    background: Option<Color>,
    caption: Option<String>,
}

fn color(dict: Option<&Dict<'_>>, key: &[u8]) -> Option<Color> {
    let components: Vec<f32> = dict?.get::<Array<'_>>(key)?.iter::<f32>().take(5).collect();
    Color::from_components(&components)
}

impl Look {
    fn new(widget: &Dict<'_>) -> Option<Self> {
        let [x0, y0, x1, y1] = super::coordinates(widget, b"Rect")?;
        let (width, height) = ((x1 - x0).abs(), (y1 - y0).abs());
        if !(width > 0. && height > 0. && width.is_finite() && height.is_finite()) {
            return None;
        }
        let characteristics = widget.get::<Dict<'_>>(b"MK");
        let rotation = characteristics
            .as_ref()
            .and_then(|mk| mk.get::<i64>(b"R"))
            .unwrap_or(0)
            .rem_euclid(360);
        let (width, height, matrix) = match rotation {
            90 => (height, width, Some([0., 1., -1., 0., width, 0.])),
            180 => (width, height, Some([-1., 0., 0., -1., width, height])),
            270 => (height, width, Some([0., -1., 1., 0., 0., height])),
            _ => (width, height, None),
        };
        let border = color(characteristics.as_ref(), b"BC").and_then(|color| {
            let (width, style, dash) = border_style(widget);
            (width > 0.).then_some(Border {
                width,
                style,
                dash,
                color,
            })
        });
        let caption = characteristics
            .as_ref()
            .and_then(|mk| mk.get::<object::String<'_>>(b"CA"))
            .map(|s| decode_text(s.as_bytes()));
        Some(Self {
            width,
            height,
            matrix,
            border,
            background: color(characteristics.as_ref(), b"BG"),
            caption,
        })
    }

    fn stream(&self) -> AppearanceStream {
        let mut stream = AppearanceStream::new([0., 0., self.width, self.height]);
        stream.matrix = self.matrix;
        stream
    }

    /// The border's thickness, doubled for the beveled and inset styles.
    fn inset(&self) -> f64 {
        self.border.as_ref().map_or(0., |b| match b.style {
            BorderStyle::Beveled | BorderStyle::Inset => 2. * b.width,
            _ => b.width,
        })
    }

    fn padding(&self) -> f64 {
        2. * self.inset().max(1.)
    }

    fn draw_box(&self, content: &mut Content) {
        let (w, h) = (self.width, self.height);
        if let Some(background) = &self.background {
            content.fill_color(background).rect(0., 0., w, h).op("f");
        }
        let Some(border) = &self.border else {
            return;
        };
        let bw = border.width;
        content.stroke_color(&border.color).line_width(bw);
        match border.style {
            BorderStyle::Underline => {
                content.move_to(Point::new(0., bw / 2.));
                content.line_to(Point::new(w, bw / 2.)).op("S");
                return;
            }
            BorderStyle::Dashed => {
                content.dash(&border.dash);
            }
            _ => {}
        }
        content.rect(bw / 2., bw / 2., w - bw, h - bw).op("S");
        if border.style == BorderStyle::Dashed {
            content.dash(&[]);
        }
        self.draw_bevel(content, border);
    }

    fn draw_bevel(&self, content: &mut Content, border: &Border) {
        let (light, dark) = match border.style {
            BorderStyle::Beveled => (
                WHITE,
                self.background
                    .as_ref()
                    .map_or(Color::Gray(0.75), |b| b.scaled(0.5)),
            ),
            BorderStyle::Inset => (Color::Gray(0.5), Color::Gray(0.75)),
            _ => return,
        };
        let (w, h, b) = (self.width, self.height, border.width);
        let p = Point::new;
        content.fill_color(&light).polygon(&[
            p(b, b),
            p(b, h - b),
            p(w - b, h - b),
            p(w - 2. * b, h - 2. * b),
            p(2. * b, h - 2. * b),
            p(2. * b, 2. * b),
        ]);
        content.op("f");
        content.fill_color(&dark).polygon(&[
            p(b, b),
            p(w - b, b),
            p(w - b, h - b),
            p(w - 2. * b, h - 2. * b),
            p(w - 2. * b, 2. * b),
            p(2. * b, 2. * b),
        ]);
        content.op("f");
    }

    fn draw_round_box(&self, content: &mut Content) {
        let size = self.width.min(self.height);
        let (x0, y0) = ((self.width - size) / 2., (self.height - size) / 2.);
        if let Some(background) = &self.background {
            content.fill_color(background);
            content.ellipse(x0, y0, x0 + size, y0 + size).op("f");
        }
        if let Some(border) = &self.border {
            let half = border.width / 2.;
            content.stroke_color(&border.color).line_width(border.width);
            content.ellipse(x0 + half, y0 + half, x0 + size - half, y0 + size - half);
            content.op("S");
        }
    }

    fn clip_inside(&self, content: &mut Content) {
        let inset = self.inset();
        content.rect(
            inset,
            inset,
            (self.width - 2. * inset).max(0.),
            (self.height - 2. * inset).max(0.),
        );
        content.op("W").op("n");
    }
}

/// The border width, style and dash pattern from /BS, else the older /Border array.
pub(super) fn border_style(annot: &Dict<'_>) -> (f64, BorderStyle, Vec<f32>) {
    let dash_of = |array: Option<Array<'_>>| -> Vec<f32> {
        let dash: Vec<f32> = array
            .map(|a| a.iter::<f32>().take(16).collect())
            .unwrap_or_default();
        if dash.iter().all(|d| d.is_finite() && *d >= 0.) && dash.iter().any(|d| *d > 0.) {
            dash
        } else {
            vec![3.]
        }
    };
    if let Some(bs) = annot.get::<Dict<'_>>(b"BS") {
        let width = bs.get::<f64>(b"W").unwrap_or(1.);
        let style = match bs.get::<Name<'_>>(b"S").as_deref() {
            Some(b"D") => BorderStyle::Dashed,
            Some(b"B") => BorderStyle::Beveled,
            Some(b"I") => BorderStyle::Inset,
            Some(b"U") => BorderStyle::Underline,
            _ => BorderStyle::Solid,
        };
        let dash = if style == BorderStyle::Dashed {
            dash_of(bs.get::<Array<'_>>(b"D"))
        } else {
            Vec::new()
        };
        return (sane_width(width), style, dash);
    }
    if let Some(border) = annot.get::<Array<'_>>(b"Border") {
        let width = border.iter::<f64>().nth(2).unwrap_or(1.);
        let dash = border.iter::<Array<'_>>().next();
        return match dash {
            Some(dash) => (sane_width(width), BorderStyle::Dashed, dash_of(Some(dash))),
            None => (sane_width(width), BorderStyle::Solid, Vec::new()),
        };
    }
    (1., BorderStyle::Solid, Vec::new())
}

fn sane_width(width: f64) -> f64 {
    if width.is_finite() {
        width.clamp(0., 100.)
    } else {
        1.
    }
}

fn text_value(mut value: Option<Object<'_>>) -> Option<String> {
    // A referenced array can lead back to itself, even through another array.
    for _ in 0..MAX_ANCESTORS {
        match value? {
            Object::String(s) => return Some(decode_text(s.as_bytes())),
            Object::Name(n) if n.len() <= 65536 => return Some(n.as_str().to_owned()),
            Object::Array(a) => value = a.iter::<Object<'_>>().next(),
            _ => return None,
        }
    }
    None
}

struct TextStyle<'l, 'a> {
    typesetter: Typesetter<'l, 'a>,
    size: f32,
    color: Color,
}

impl<'l, 'a> TextStyle<'l, 'a> {
    fn new(da: &DefaultAppearance, form: &'l AcroForm<'a>) -> Self {
        let font = da.font.as_deref().unwrap_or(b"Helv");
        Self {
            typesetter: Typesetter::new(&form.library, form.fonts.as_ref(), font),
            size: da.size,
            color: da.color.clone(),
        }
    }

    fn shape(&mut self, text: &str, multiline: bool) -> Option<Vec<Cluster>> {
        self.typesetter.shape(text, multiline)
    }

    fn advance(&self, clusters: &[Cluster]) -> f64 {
        f64::from(typeset::width(clusters) * self.size / 1000.)
    }

    /// The baseline that centres the font's ascent and descent in a band.
    fn centered_baseline(&self, bottom: f64, height: f64) -> f64 {
        let ascent = f64::from(self.typesetter.ascent * self.size / 1000.);
        let descent = f64::from(self.typesetter.descent * self.size / 1000.);
        bottom + (height - (ascent - descent)) / 2. - descent
    }

    fn leading(&self) -> f64 {
        f64::from(self.size * LINE_SPACING)
    }

    fn show(&self, stream: &mut AppearanceStream, clusters: &[Cluster], x: f64, y: f64) {
        self.typesetter
            .draw_line(stream, clusters, x, y, self.size, &self.color);
    }
}

fn aligned_x(quadding: i64, left: f64, right: f64, advance: f64) -> f64 {
    match quadding {
        1 => (left + right - advance) / 2.,
        2 => right - advance,
        _ => left,
    }
}

/// Size for one line that fills the height, then shrinks until the text fits.
fn single_line_size(clusters: &[Cluster], width: f64, height: f64) -> f32 {
    let by_height = height / 1.35;
    let advance = f64::from(typeset::width(clusters)) / 1000.;
    let by_width = if advance > 0. {
        width / advance
    } else {
        by_height
    };
    by_height.min(by_width).max(1.) as f32
}

fn text_field(field: &Field<'_>, form: &AcroForm<'_>, look: &Look) -> Option<AppearanceStream> {
    let flags = field.flags();
    let mut stream = look.stream();
    let da = field.default_appearance(form);
    let mut style = TextStyle::new(&da, form);
    let max_len = field.get::<u32>(b"MaxLen").unwrap_or(0) as usize;
    let comb =
        flags & COMB != 0 && flags & (MULTILINE | PASSWORD | FILE_SELECT) == 0 && max_len > 0;
    look.draw_box(&mut stream.content);
    if comb {
        draw_comb_dividers(&mut stream.content, look, max_len.min(MAX_COMB_CELLS));
    }
    stream.content.name(b"Tx").op("BMC");
    let value = if flags & PASSWORD == 0 {
        text_value(field.get::<Object<'_>>(b"V")).unwrap_or_default()
    } else {
        String::new()
    };
    let clusters = style.shape(&value, flags & MULTILINE != 0)?;
    if !clusters.is_empty() {
        stream.content.op("q");
        look.clip_inside(&mut stream.content);
        if comb {
            show_comb(
                &mut stream,
                &mut style,
                look,
                &clusters,
                max_len,
                field.quadding(form),
            );
        } else if flags & MULTILINE != 0 {
            show_multiline(
                &mut stream,
                &mut style,
                look,
                &clusters,
                field.quadding(form),
            );
        } else {
            show_single_line(
                &mut stream,
                &mut style,
                look,
                &clusters,
                field.quadding(form),
            );
        }
        stream.content.op("Q");
    }
    stream.content.op("EMC");
    Some(stream)
}

fn draw_comb_dividers(content: &mut Content, look: &Look, cells: usize) {
    let Some(border) = &look.border else {
        return;
    };
    let cell = look.width / cells as f64;
    content.stroke_color(&border.color).line_width(border.width);
    for i in 1..cells {
        let x = cell * i as f64;
        content
            .move_to(Point::new(x, 0.))
            .line_to(Point::new(x, look.height));
    }
    content.op("S");
}

fn show_single_line(
    stream: &mut AppearanceStream,
    style: &mut TextStyle<'_, '_>,
    look: &Look,
    clusters: &[Cluster],
    quadding: i64,
) {
    let (padding, inset) = (look.padding(), look.inset());
    let inner_width = look.width - 2. * padding;
    let inner_height = look.height - 2. * inset;
    if style.size == 0. {
        style.size = single_line_size(clusters, inner_width, inner_height);
    }
    let x = aligned_x(
        quadding,
        padding,
        look.width - padding,
        style.advance(clusters),
    );
    let y = style.centered_baseline(inset, inner_height);
    style.show(stream, clusters, x, y);
}

fn show_multiline(
    stream: &mut AppearanceStream,
    style: &mut TextStyle<'_, '_>,
    look: &Look,
    clusters: &[Cluster],
    quadding: i64,
) {
    let padding = look.padding();
    let inner_width = (look.width - 2. * padding).max(1.) as f32;
    let inner_height = look.height - 2. * look.inset();
    let limit = |size: f32| inner_width * 1000. / size;
    if style.size == 0. {
        style.size = DEFAULT_SIZE;
        while style.size > 4. {
            let lines = typeset::wrap(clusters, limit(style.size), MAX_LINES);
            if lines.len() as f64 * style.leading() <= inner_height {
                break;
            }
            style.size -= 1.;
        }
    }
    let lines = typeset::wrap(clusters, limit(style.size), MAX_LINES);
    let ascent = f64::from(style.typesetter.tallest_ascent * style.size / 1000.);
    let first = look.height - padding - ascent;
    for (i, line) in lines.into_iter().enumerate() {
        let y = first - i as f64 * style.leading();
        if y < -style.leading() {
            break;
        }
        let line = &clusters[line];
        let x = aligned_x(quadding, padding, look.width - padding, style.advance(line));
        style.show(stream, line, x, y);
    }
}

fn show_comb(
    stream: &mut AppearanceStream,
    style: &mut TextStyle<'_, '_>,
    look: &Look,
    clusters: &[Cluster],
    max_len: usize,
    quadding: i64,
) {
    let cells = max_len.min(MAX_COMB_CELLS);
    let cell = look.width / cells as f64;
    let clusters = &clusters[..clusters.len().min(cells)];
    let free = cells - clusters.len();
    let first = match quadding {
        1 => free / 2,
        2 => free,
        _ => 0,
    };
    let inset = look.inset();
    if style.size == 0. {
        let widest = clusters.iter().map(|c| c.advance).fold(0., f32::max);
        let by_width = if widest > 0. {
            cell * 1000. / f64::from(widest)
        } else {
            cell
        };
        style.size = ((look.height - 2. * inset) / 1.35).min(by_width).max(1.) as f32;
    }
    let y = style.centered_baseline(inset, look.height - 2. * inset);
    let placed: Vec<(&[Mark], f64)> = clusters
        .iter()
        .enumerate()
        .map(|(i, cluster)| {
            let advance = f64::from(cluster.advance * style.size / 1000.);
            (
                cluster.marks.as_slice(),
                cell * (first + i) as f64 + (cell - advance) / 2.,
            )
        })
        .collect();
    style
        .typesetter
        .draw(stream, &placed, y, style.size, &style.color);
}

struct Choice {
    export: String,
    display: String,
}

fn options(field: &Field<'_>) -> Vec<Choice> {
    let Some(opt) = field.get::<Array<'_>>(b"Opt") else {
        return Vec::new();
    };
    let mut remaining = 1 << 20;
    opt.iter::<Object<'_>>()
        .take(10_000)
        .filter_map(|item| match item {
            Object::Array(pair) => {
                let mut parts = pair.iter::<Object<'_>>();
                let export = text_value(parts.next())?;
                let display = text_value(parts.next()).unwrap_or_else(|| export.clone());
                Some(Choice { export, display })
            }
            other => text_value(Some(other)).map(|text| Choice {
                export: text.clone(),
                display: text,
            }),
        })
        .take_while(|item| {
            remaining -= (item.display.len() + item.export.len()) as i64;
            remaining >= 0
        })
        .collect()
}

fn selected_values(field: &Field<'_>) -> Vec<String> {
    let mut remaining = 1 << 20;
    match field.get::<Object<'_>>(b"V") {
        Some(Object::Array(values)) => values
            .iter::<Object<'_>>()
            .take(10_000)
            .filter_map(|v| text_value(Some(v)))
            .take_while(|s| {
                remaining -= s.len() as i64;
                remaining >= 0
            })
            .collect(),
        value => text_value(value).into_iter().collect(),
    }
}

fn choice_field(field: &Field<'_>, form: &AcroForm<'_>, look: &Look) -> Option<AppearanceStream> {
    let mut stream = look.stream();
    let da = field.default_appearance(form);
    let mut style = TextStyle::new(&da, form);
    let options = options(field);
    let values = selected_values(field);
    look.draw_box(&mut stream.content);
    stream.content.name(b"Tx").op("BMC");
    stream.content.op("q");
    look.clip_inside(&mut stream.content);
    if field.flags() & COMBO != 0 {
        let shown = values.first().map(|value| {
            options
                .iter()
                .find(|o| &o.export == value)
                .map_or(value.as_str(), |o| o.display.as_str())
        });
        let clusters = style.shape(shown.unwrap_or_default(), false)?;
        if !clusters.is_empty() {
            show_single_line(
                &mut stream,
                &mut style,
                look,
                &clusters,
                field.quadding(form),
            );
        }
    } else {
        show_list(
            &mut stream,
            &mut style,
            look,
            field,
            &options,
            &values,
            field.quadding(form),
        )?;
    }
    stream.content.op("Q").op("EMC");
    Some(stream)
}

fn show_list(
    stream: &mut AppearanceStream,
    style: &mut TextStyle<'_, '_>,
    look: &Look,
    field: &Field<'_>,
    options: &[Choice],
    values: &[String],
    quadding: i64,
) -> Option<()> {
    if style.size == 0. {
        style.size = DEFAULT_SIZE;
    }
    let indices: HashSet<usize> = field
        .get::<Array<'_>>(b"I")
        .map(|a| a.iter::<usize>().take(10_000).collect())
        .unwrap_or_default();
    let selected: HashSet<_> = values.iter().collect();
    let is_selected = |i: usize, option: &Choice| {
        if indices.is_empty() {
            selected.contains(&option.export)
        } else {
            indices.contains(&i)
        }
    };
    let top = field.get::<usize>(b"TI").unwrap_or(0).min(options.len());
    let (inset, padding) = (look.inset(), look.padding());
    let leading = style.leading();
    let visible = ((look.height - 2. * inset) / leading).ceil().max(0.) as usize;
    let rows = options
        .iter()
        .enumerate()
        .skip(top)
        .take(visible.min(MAX_LINES));
    let row_bottom = |row: usize| look.height - inset - (row + 1) as f64 * leading;
    let content = &mut stream.content;
    for (row, (i, option)) in rows.clone().enumerate() {
        if is_selected(i, option) {
            content.fill_color(&SELECTION);
            content.rect(inset, row_bottom(row), look.width - 2. * inset, leading);
            content.op("f");
        }
    }
    for (row, (_, option)) in rows.enumerate() {
        let clusters = style.shape(&option.display, false)?;
        let x = aligned_x(
            quadding,
            padding,
            look.width - padding,
            style.advance(&clusters),
        );
        let y = style.centered_baseline(row_bottom(row), leading);
        style.show(stream, &clusters, x, y);
    }
    Some(())
}

fn button(field: &Field<'_>, form: &AcroForm<'_>, look: &Look) -> Option<Appearance> {
    let flags = field.flags();
    if flags & PUSHBUTTON != 0 {
        return push_button(field, form, look).map(single);
    }
    let radio = flags & RADIO != 0;
    let widget = field.widget();
    let current = widget.get::<Name<'_>>(b"AS").map(|n| n.to_vec());
    let on_name = on_state(widget, current.as_deref())
        .or_else(|| {
            (!radio)
                .then(|| field.get::<Name<'_>>(b"V").map(|n| n.to_vec()))
                .flatten()
        })
        .filter(|name| name.as_slice() != b"Off")
        .or_else(|| (!radio).then(|| b"Yes".to_vec()));
    let is_on = match &current {
        Some(state) => state.as_slice() != b"Off",
        None => {
            let value = field.get::<Name<'_>>(b"V");
            on_name.is_some() && value.as_deref() == on_name.as_deref()
        }
    };
    let caption = look
        .caption
        .as_deref()
        .and_then(|c| c.bytes().next())
        .unwrap_or(if radio { b'l' } else { b'4' });
    let round = radio && caption == b'l';
    let da = field.default_appearance(form);
    let mut states = vec![(b"Off".to_vec(), check_box(look, round, None, &da))];
    if let Some(on_name) = &on_name {
        states.insert(
            0,
            (
                on_name.clone(),
                check_box(
                    look,
                    round,
                    Some((caption, form.library.symbol_width(caption))),
                    &da,
                ),
            ),
        );
    }
    let state = current.is_none().then(|| match (&on_name, is_on) {
        (Some(on_name), true) => on_name.clone(),
        _ => b"Off".to_vec(),
    });
    Some(Appearance {
        normal: Normal::States(states),
        state,
    })
}

/// The name of a button's on state from an appearance dictionary or its current state.
fn on_state(widget: &Dict<'_>, current: Option<&[u8]>) -> Option<Vec<u8>> {
    let appearances = widget.get::<Dict<'_>>(b"AP");
    let listed = [b"N".as_slice(), b"D"].into_iter().find_map(|key| {
        let states = appearances.as_ref()?.get::<Dict<'_>>(key)?;
        states.keys().find(|k| &**k != b"Off").map(|k| k.to_vec())
    });
    listed.or_else(|| current.filter(|c| *c != b"Off").map(<[u8]>::to_vec))
}

fn check_box(
    look: &Look,
    round: bool,
    symbol: Option<(u8, f32)>,
    da: &DefaultAppearance,
) -> AppearanceStream {
    let mut stream = look.stream();
    if round {
        look.draw_round_box(&mut stream.content);
    } else {
        look.draw_box(&mut stream.content);
    }
    let Some((symbol, symbol_width)) = symbol else {
        return stream;
    };
    let name = stream.font(&FontSource::Standard("ZapfDingbats"));
    let advance = f64::from(symbol_width) / 1000.;
    let inset = look.inset();
    let inner = (look.width.min(look.height) - 2. * inset).max(0.);
    let size = if da.size > 0. {
        f64::from(da.size)
    } else {
        let fill = if round { 0.5 } else { 0.8 };
        fill * inner / advance.max(0.7)
    };
    const SYMBOL_HEIGHT: f64 = 0.7;
    let x = (look.width - advance * size) / 2.;
    let y = (look.height - SYMBOL_HEIGHT * size) / 2.;
    let content = &mut stream.content;
    content.op("q").op("BT").name(&name).number(size).op("Tf");
    content.fill_color(&da.color);
    content
        .number(x)
        .number(y)
        .op("Td")
        .string(&[symbol])
        .op("Tj");
    content.op("ET").op("Q");
    stream
}

fn push_button(field: &Field<'_>, form: &AcroForm<'_>, look: &Look) -> Option<AppearanceStream> {
    let mut stream = look.stream();
    look.draw_box(&mut stream.content);
    let da = field.default_appearance(form);
    let mut style = TextStyle::new(&da, form);
    let clusters = style.shape(look.caption.as_deref().unwrap_or_default(), false)?;
    if !clusters.is_empty() {
        stream.content.op("q");
        look.clip_inside(&mut stream.content);
        show_single_line(&mut stream, &mut style, look, &clusters, 1);
        stream.content.op("Q");
    }
    Some(stream)
}
