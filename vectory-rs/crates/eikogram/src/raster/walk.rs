//! The display-list walk: state, clips, paint, and surface export.

use std::collections::HashMap;

use crate::{
    Arrangement, BareRect, ClipShape, Color, Dash, DeviceBrush, DevicePaint, Draw, DrawBody,
    Drawing, Fill, FillStyle, Item, LineCap as ModelLineCap, LineJoin as ModelLineJoin, LossReport,
    Matrix, PathGeometry, PathPaint, Stroke, Width,
};
use eikopixel::Surface;
use tiny_skia::{
    Color as SkColor, FillRule, LineCap, LineJoin, Mask, Paint, Path, Pixmap, Stroke as SkStroke,
    StrokeDash, Transform,
};

use super::geometry;
use super::RasterOptions;

/// A saved canvas state (transform and clip).
struct SavedState {
    ctm: Transform,
    clip: Option<Mask>,
}

/// A fully resolved stroke in the draw's path-coordinate units.
struct StrokeSpec {
    color: Color,
    /// The stroke's alpha in `0..=1` (the stroke opacity multiplied with the
    /// run opacity).
    alpha: f32,
    width: f64,
    dash: Option<Vec<f64>>,
    cap: LineCap,
    join: LineJoin,
    miter_limit: f32,
}

/// A resolved fill: colour and alpha in `0..=1`.
struct FillSpec {
    color: Color,
    alpha: f32,
}

struct Renderer {
    pixmap: Pixmap,
    width: u32,
    height: u32,
    canvas_scale: f64,
    /// The current transform from record device coordinates to pixels
    /// (base pixel scale, preamble, and open transform groups).
    ctm: Transform,
    /// The current canvas clip region, if any clip is active.
    clip: Option<Mask>,
    stack: Vec<SavedState>,
    clip_defs: HashMap<u32, PathGeometry>,
    /// The clip bracket of the currently open joined-run chain.
    scope_clip: Option<Mask>,
    losses: LossReport,
}

pub(crate) fn render(drawing: &Drawing, options: &RasterOptions) -> Result<Surface, LossReport> {
    let canvas = &drawing.canvas;
    if !options.scale.is_finite() || options.scale <= 0.0 {
        return Err(LossReport::loss(
            "invalid-options",
            format!(
                "raster scale must be finite and positive, got {}",
                options.scale
            ),
        ));
    }
    if canvas.scale == 0 {
        return Err(LossReport::loss(
            "invalid-canvas",
            "canvas device scale is zero",
        ));
    }
    let pixel_width = canvas.width * options.scale;
    let pixel_height = canvas.height * options.scale;
    if !pixel_width.is_finite()
        || !pixel_height.is_finite()
        || pixel_width <= 0.0
        || pixel_height <= 0.0
    {
        return Err(LossReport::loss(
            "invalid-canvas",
            format!(
                "canvas {}x{} at scale {} has no raster extent",
                canvas.width, canvas.height, options.scale
            ),
        ));
    }
    let Some(width) = whole_pixels(pixel_width) else {
        return Err(LossReport::loss(
            "invalid-canvas",
            format!("canvas width {pixel_width} does not fit a surface"),
        ));
    };
    let Some(height) = whole_pixels(pixel_height) else {
        return Err(LossReport::loss(
            "invalid-canvas",
            format!("canvas height {pixel_height} does not fit a surface"),
        ));
    };
    let Some(mut pixmap) = Pixmap::new(width, height) else {
        return Err(LossReport::loss(
            "invalid-canvas",
            format!("cannot allocate a {width}x{height} pixel surface"),
        ));
    };
    if let Some(background) = options.background {
        pixmap.fill(SkColor::from_rgba8(
            background[0],
            background[1],
            background[2],
            background[3],
        ));
    }

    let canvas_scale = canvas.scale as f64;
    let pixels_per_device = options.scale / canvas_scale;
    let base = Transform::from_scale(pixels_per_device as f32, pixels_per_device as f32);
    // The preamble anchor is in drawing user units: scale it into device
    // units so the base transform maps it to pixels.
    let preamble = Transform::from_translate(
        (canvas.preamble.tx * canvas_scale) as f32,
        (canvas.preamble.ty * canvas_scale) as f32,
    );
    let mut renderer = Renderer {
        pixmap,
        width,
        height,
        canvas_scale,
        ctm: base.pre_concat(preamble),
        clip: None,
        stack: Vec::new(),
        clip_defs: HashMap::new(),
        scope_clip: None,
        losses: LossReport::faithful(),
    };
    renderer.run(&drawing.items);

    if !renderer.losses.is_faithful() {
        return Err(renderer.losses);
    }
    let pixels = renderer.pixmap.take_demultiplied();
    Surface::from_rgba8(width, height, pixels).map_err(lift_surface_loss)
}

/// Lifts an `eikopixel::LossReport` into the eikogram loss vocabulary.
fn lift_surface_loss(loss: eikopixel::LossReport) -> LossReport {
    let mut report = LossReport::faithful();
    for message in loss.into_losses() {
        report.push("surface-export", message);
    }
    report
}

/// Rounds a pixel extent up to whole pixels, snapping floating-point noise
/// near an integer down to that integer.
fn whole_pixels(extent: f64) -> Option<u32> {
    let rounded = (extent - 1e-6).ceil();
    if !rounded.is_finite() || rounded < 1.0 || rounded > f64::from(u32::MAX) {
        return None;
    }
    Some(rounded as u32)
}

fn matrix_transform(matrix: &Matrix) -> Transform {
    // The model is a row-vector matrix: x' = m11*x + m21*y + dx,
    // y' = m12*x + m22*y + dy — matching tiny-skia's from_row(sx, ky, kx, sy, tx, ty).
    Transform::from_row(
        matrix.m11 as f32,
        matrix.m12 as f32,
        matrix.m21 as f32,
        matrix.m22 as f32,
        matrix.dx as f32,
        matrix.dy as f32,
    )
}

impl Renderer {
    fn loss(&mut self, code: &str, detail: impl Into<String>) {
        self.losses.push(code, detail);
    }

    fn push_state(&mut self) {
        self.stack.push(SavedState {
            ctm: self.ctm,
            clip: self.clip.clone(),
        });
    }

    fn pop_state(&mut self, item: &str) {
        match self.stack.pop() {
            Some(state) => {
                self.ctm = state.ctm;
                self.clip = state.clip;
            }
            None => self.loss(
                "unbalanced-state",
                format!("{item} with no matching state push"),
            ),
        }
    }

    fn run(&mut self, items: &[Item]) {
        for item in items {
            match item {
                Item::GroupOpen { transform } => {
                    self.push_state();
                    self.ctm = self.ctm.pre_concat(matrix_transform(transform));
                }
                Item::GroupClose => self.pop_state("GroupClose"),
                Item::StatePush => self.push_state(),
                Item::StatePop => self.pop_state("StatePop"),
                Item::DefineClip(def) => {
                    let geometry = match &def.shape {
                        ClipShape::Bounds(geometry) | ClipShape::Path(geometry) => geometry,
                    };
                    self.clip_defs.insert(def.id, geometry.clone());
                }
                Item::DefineRasterPattern(_) | Item::DefineHatchPattern(_) => {
                    // Definitions paint nothing on their own; a fill that
                    // references one records the loss when it is used.
                }
                Item::ClipRectangle(rect) => {
                    let path = geometry::rect_path(*rect);
                    self.intersect_clip(path.as_ref(), self.ctm);
                }
                Item::ClipReset => {
                    self.clip = None;
                }
                Item::ClipFromPath => {
                    self.loss(
                        "clip-from-path",
                        "ClipFromPath carries no path geometry; canvas clip left unchanged",
                    );
                }
                Item::Draw(draw) => self.draw(draw),
            }
            // A joined clip-bracket chain covers only directly adjacent
            // draws; any other item ends it.
            if !matches!(item, Item::Draw(_)) {
                self.scope_clip = None;
            }
        }
    }

    /// Builds a full-surface mask holding `path` transformed into pixels; an
    /// absent path is the empty clip region (blocks every pixel).
    fn clip_mask(&self, path: Option<&Path>, transform: Transform) -> Mask {
        let mut mask = Mask::new(self.width, self.height).expect("mask matches the pixmap");
        if let Some(path) = path {
            mask.fill_path(path, FillRule::Winding, true, transform);
        }
        mask
    }

    /// Intersects the current canvas clip with a path under `transform`.
    fn intersect_clip(&mut self, path: Option<&Path>, transform: Transform) {
        match &mut self.clip {
            Some(mask) => match path {
                Some(path) => mask.intersect_path(path, FillRule::Winding, true, transform),
                None => mask.clear(),
            },
            None => self.clip = Some(self.clip_mask(path, transform)),
        }
    }

    fn draw(&mut self, draw: &Draw) {
        // The clip-bracket scope: a bracket opens a scope that stays open
        // across the following joined runs (`clip_join`).
        let scope_clip = if draw.clip_join {
            match &self.scope_clip {
                Some(mask) => Some(mask.clone()),
                None => {
                    self.loss("clip-join", "clip_join draw has no preceding clip bracket");
                    None
                }
            }
        } else if let Some(rect) = draw.clip_bracket {
            let path = geometry::rect_path(rect);
            let mask = self.clip_mask(path.as_ref(), self.ctm);
            self.scope_clip = Some(mask.clone());
            Some(mask)
        } else {
            self.scope_clip = None;
            None
        };

        // The path's coordinate space and the transform that takes it to
        // pixels: record coordinates are drawing user units scaled by the
        // run's device scale (the canvas scale unless a finer override).
        let canvas_scale = self.canvas_scale;
        let mut run_scale = match draw.scale {
            Some(0) => {
                self.loss(
                    "draw-scale",
                    "draw scale override is zero; canvas scale used",
                );
                canvas_scale
            }
            Some(scale) => scale as f64,
            None => canvas_scale,
        };

        // Resolve the body into a path in its own coordinate space.
        let mut bare_fill = None;
        let path = match &draw.body {
            DrawBody::Shape(shape) => geometry::shape_path(shape.kind),
            DrawBody::Path(path_draw) => geometry::path_draw(path_draw),
            DrawBody::Text(text) => {
                self.loss(
                    "text",
                    format!(
                        "text run {:?} is not rasterized (glyph rendering is not modelled)",
                        text.content
                    ),
                );
                return;
            }
            DrawBody::Image(image) => {
                let kind = match image.raster.format {
                    crate::RasterFormat::Png => "PNG",
                    crate::RasterFormat::Jpeg { .. } => "JPEG",
                };
                self.loss("image", format!("embedded {kind} image is not rasterized"));
                return;
            }
            DrawBody::BareRect(rect) => match bare_rect(rect) {
                Some((rect_path, color)) => {
                    // BareRect attribute values are user-space text.
                    run_scale = 1.0;
                    bare_fill = Some(color);
                    Some(rect_path)
                }
                None => {
                    self.loss(
                        "bare-rect",
                        "provenance rectangle attributes could not be parsed",
                    );
                    return;
                }
            },
        };
        let Some(path) = path else {
            // Degenerate or empty geometry renders nothing.
            return;
        };

        // The run's own transform: record units -> canvas device units
        // (run-scale correction, viewport origin), then its world transform.
        let scale = canvas_scale / run_scale;
        let (origin_x, origin_y) = draw
            .origin
            .map(|origin| {
                (
                    origin.x as f64 * canvas_scale,
                    origin.y as f64 * canvas_scale,
                )
            })
            .unwrap_or((0.0, 0.0));
        let mut draw_transform = Transform::from_row(
            scale as f32,
            0.0,
            0.0,
            scale as f32,
            origin_x as f32,
            origin_y as f32,
        );
        if let Some(world) = &draw.world_transform {
            draw_transform = draw_transform.pre_concat(matrix_transform(world));
        }
        let transform = self.ctm.pre_concat(draw_transform);

        // Resolve the paint. A drawing carries its paint either in the
        // normalized `PathPaint` (EMF projections, hand-built drawings) or
        // in the resolved `DevicePaint` (the SVG ingest populates only the
        // device paint and leaves `PathPaint` empty).
        let fill_enabled = !matches!(draw.arrangement, Arrangement::ContourOpen { .. });
        let model_paint =
            draw.paint.fill.is_some() || draw.paint.stroke.is_some() || draw.paint.stroke_from_fill;
        let (mut fill_spec, mut stroke_spec) = if model_paint {
            resolve_model_paint(&draw.paint, fill_enabled, run_scale, &mut self.losses)
        } else if let Some(device_paint) = &draw.device_paint {
            resolve_device_paint(
                device_paint,
                fill_enabled,
                run_scale,
                canvas_scale,
                &mut self.losses,
            )
        } else {
            (None, None)
        };
        // The run's overall opacity multiplies both paints. When both are
        // painted, the element-level compositing differs from applying the
        // alpha to each paint separately (the overlap region composits
        // twice); that discrepancy is recorded rather than silently
        // approximated.
        #[cfg(feature = "gradients")]
        let run_opacity = clamp_alpha(draw.paint.opacity);
        #[cfg(feature = "gradients")]
        if run_opacity < 1.0 {
            if fill_spec.is_some() && stroke_spec.is_some() {
                self.loss(
                    "paint-opacity",
                    "run opacity with both fill and stroke is applied per paint, \
                     not as a composited layer",
                );
            }
            if let Some(fill) = &mut fill_spec {
                fill.alpha = clamp_alpha(fill.alpha * run_opacity);
            }
            if let Some(stroke) = &mut stroke_spec {
                stroke.alpha = clamp_alpha(stroke.alpha * run_opacity);
            }
        }
        if let Some(color) = bare_fill {
            fill_spec = Some(FillSpec { color, alpha: 1.0 });
            stroke_spec = None;
        }

        // Compose the mask for this run: the canvas clip, the joined clip
        // scope, and the run's own clip reference.
        let mut mask = self.clip.clone();
        if let Some(scope) = scope_clip {
            mask = combine_masks(mask, scope);
        }
        if let Some(clip_id) = draw.paint.clip {
            match self.clip_defs.get(&clip_id).cloned() {
                Some(geometry) => {
                    let clip_path = geometry::geometry_path(&geometry);
                    let extra = self.clip_mask(clip_path.as_ref(), self.ctm);
                    mask = combine_masks(mask, extra);
                }
                None => self.loss(
                    "clip-reference",
                    format!("clip id {clip_id} is not defined"),
                ),
            }
        }

        if let Some(fill) = fill_spec {
            let mut paint = Paint::default();
            paint.set_color(SkColor::from_rgba8(
                fill.color.red,
                fill.color.green,
                fill.color.blue,
                alpha_byte(fill.alpha),
            ));
            paint.anti_alias = true;
            self.pixmap
                .fill_path(&path, &paint, FillRule::Winding, transform, mask.as_ref());
        }

        if let Some(spec) = stroke_spec {
            if let Some(stroke) = build_stroke(&spec, &mut self.losses) {
                let mut paint = Paint::default();
                paint.set_color(SkColor::from_rgba8(
                    spec.color.red,
                    spec.color.green,
                    spec.color.blue,
                    alpha_byte(spec.alpha),
                ));
                paint.anti_alias = true;
                self.pixmap
                    .stroke_path(&path, &paint, &stroke, transform, mask.as_ref());
            }
        }
    }
}

/// Combines two clip masks by multiplying their coverage bytes.
fn combine_masks(base: Option<Mask>, extra: Mask) -> Option<Mask> {
    match base {
        Some(mut base) => {
            for (a, b) in base.data_mut().iter_mut().zip(extra.data()) {
                let product = u32::from(*a) * u32::from(*b) + 128;
                *a = ((product + (product >> 8)) >> 8) as u8;
            }
            Some(base)
        }
        None => Some(extra),
    }
}

/// Resolves paint from the normalized [`PathPaint`] vocabulary.
fn resolve_model_paint(
    paint: &PathPaint,
    fill_enabled: bool,
    run_scale: f64,
    losses: &mut LossReport,
) -> (Option<FillSpec>, Option<StrokeSpec>) {
    let mut fill_color = None;
    if fill_enabled {
        if let Some(fill) = &paint.fill {
            match &fill.style {
                FillStyle::None => {}
                FillStyle::Solid { color } => {
                    fill_color = Some(FillSpec {
                        color: *color,
                        alpha: clamp_alpha(fill_opacity(fill)),
                    });
                }
                #[cfg(feature = "gradients")]
                FillStyle::Gradient(_) => {
                    losses.push("gradient-fill", "gradient fill is not rasterized");
                }
                FillStyle::PatternRef { id } => {
                    losses.push(
                        "pattern-fill",
                        format!("pattern fill {id:?} is not rasterized"),
                    );
                }
                FillStyle::HatchRef { id } => {
                    losses.push("hatch-fill", format!("hatch fill {id:?} is not rasterized"));
                }
            }
        }
    }

    let mut stroke = None;
    match &paint.stroke {
        None => {
            if paint.stroke_from_fill {
                match &fill_color {
                    Some(fill) => {
                        stroke = Some(StrokeSpec {
                            color: fill.color,
                            alpha: fill.alpha,
                            width: run_scale,
                            dash: None,
                            cap: LineCap::Butt,
                            join: LineJoin::Miter,
                            miter_limit: 4.0,
                        });
                    }
                    None => losses.push(
                        "stroke-from-fill",
                        "stroke_from_fill is set without a solid fill colour",
                    ),
                }
            }
        }
        Some(Stroke::NoneWithZeroWidth) => {}
        Some(Stroke::FromFill { color }) => {
            stroke = Some(StrokeSpec {
                color: *color,
                alpha: 1.0,
                width: run_scale,
                dash: None,
                cap: LineCap::Butt,
                join: LineJoin::Miter,
                miter_limit: 4.0,
            });
        }
        Some(
            solid @ Stroke::Solid {
                color,
                width,
                dash,
                cap,
                join,
                ..
            },
        ) => {
            let width_user = match width {
                Width::OnePixel | Width::OneLegacy => Some(1.0),
                Width::Scaled(value) => Some(*value),
                Width::Count(value) => Some(*value as f64),
                Width::Zero => None,
            };
            if let Some(width_user) = width_user {
                if width_user.is_finite() && width_user > 0.0 {
                    let dash = dash
                        .as_ref()
                        .map(|Dash(values)| values.iter().map(|v| v * run_scale).collect());
                    let (line_join, miter_limit) = match join {
                        None => (LineJoin::Miter, 4.0),
                        Some(ModelLineJoin::Round) => (LineJoin::Round, 4.0),
                        Some(ModelLineJoin::Bevel) => (LineJoin::Bevel, 4.0),
                        Some(ModelLineJoin::Miter { limit }) => {
                            if limit.is_finite() && *limit >= 1.0 {
                                (LineJoin::Miter, *limit as f32)
                            } else {
                                losses.push(
                                    "stroke-join",
                                    format!("miter limit {limit} is not usable; default 4 used"),
                                );
                                (LineJoin::Miter, 4.0)
                            }
                        }
                    };
                    let line_cap = match cap {
                        None | Some(ModelLineCap::Butt) => LineCap::Butt,
                        Some(ModelLineCap::Round) => LineCap::Round,
                        Some(ModelLineCap::Square) => LineCap::Square,
                    };
                    stroke = Some(StrokeSpec {
                        color: *color,
                        alpha: clamp_alpha(stroke_opacity(solid)),
                        width: width_user * run_scale,
                        dash,
                        cap: line_cap,
                        join: line_join,
                        miter_limit,
                    });
                }
            }
        }
    }
    (fill_color, stroke)
}

/// GDI pen-style dash patterns (the reference renderer's lengths per pen
/// style, in user units before the pen's stored scale).
const GDI_DASH_PATTERNS: [&[f64]; 5] = [
    &[],
    &[5.0, 5.0],
    &[1.0, 1.0],
    &[5.0, 5.0, 1.0, 5.0],
    &[5.0, 5.0, 1.0, 1.0, 1.0, 5.0],
];

/// Resolves paint from the resolved [`DevicePaint`] vocabulary (the SVG
/// ingest's carrier): the pen's style bitmask encodes the dash family, the
/// geometric bit, the end cap, and the line join.
fn resolve_device_paint(
    paint: &DevicePaint,
    fill_enabled: bool,
    run_scale: f64,
    canvas_scale: f64,
    losses: &mut LossReport,
) -> (Option<FillSpec>, Option<StrokeSpec>) {
    let mut fill_color = None;
    if fill_enabled {
        match &paint.brush {
            None => {}
            Some(DeviceBrush::Solid { style, color }) => match *style {
                0 => {
                    fill_color = Some(FillSpec {
                        color: *color,
                        alpha: 1.0,
                    });
                }
                1 => {}
                other => losses.push(
                    "brush-style",
                    format!("brush style {other} is not rasterized"),
                ),
            },
            Some(DeviceBrush::Pattern { id }) => {
                losses.push(
                    "pattern-fill",
                    format!("pattern brush {id:?} is not rasterized"),
                );
            }
        }
    }

    let Some(pen) = &paint.pen else {
        return (fill_color, None);
    };
    let base_style = pen.style & 0x0F;
    if base_style == 5 {
        // PS_NULL
        return (fill_color, None);
    }
    if base_style == 6 || base_style == 7 {
        losses.push(
            "pen-style",
            format!("pen style {base_style} is not representable; solid used"),
        );
    }
    let geometric = pen.style & 0x0001_0000 != 0;
    let (width_user, dash_scale) = if geometric {
        (
            pen.width.x as f64 / canvas_scale,
            pen.width.x as f64 / canvas_scale,
        )
    } else {
        // A cosmetic pen is a literal one-pixel (one drawing user unit)
        // pen; the canonical cosmetic dash carries its stored scale in the
        // width slot.
        let stored = pen.width.x as f64;
        (1.0, if stored > 0.0 { stored } else { 1.0 })
    };
    if !width_user.is_finite() || width_user <= 0.0 {
        return (fill_color, None);
    }
    let cap = match pen.style & 0x0300 {
        0x0200 => LineCap::Butt,
        0x0100 => LineCap::Square,
        _ => LineCap::Round,
    };
    let join = match pen.style & 0x3000 {
        0x1000 => LineJoin::Bevel,
        0x2000 => LineJoin::Miter,
        _ => LineJoin::Round,
    };
    let dash = match GDI_DASH_PATTERNS.get(base_style as usize) {
        Some(pattern) if !pattern.is_empty() => Some(
            pattern
                .iter()
                .map(|length| length * dash_scale * run_scale)
                .collect(),
        ),
        _ => None,
    };
    let miter_limit = paint
        .miter_limit
        .filter(|limit| limit.is_finite() && *limit >= 1.0 && *limit <= 1000.0)
        .unwrap_or(10.0);
    (
        fill_color,
        Some(StrokeSpec {
            color: pen.color,
            alpha: 1.0,
            width: width_user * run_scale,
            dash,
            cap,
            join,
            miter_limit,
        }),
    )
}

/// The fill's opacity: the `Fill::opacity` field with the `gradients`
/// feature, fully opaque without it.
#[cfg(feature = "gradients")]
fn fill_opacity(fill: &Fill) -> f32 {
    fill.opacity
}

#[cfg(not(feature = "gradients"))]
fn fill_opacity(_fill: &Fill) -> f32 {
    1.0
}

/// The stroke's opacity: `Stroke::Solid::opacity` with the `gradients`
/// feature, fully opaque without it.
#[cfg(feature = "gradients")]
fn stroke_opacity(stroke: &Stroke) -> f32 {
    match stroke {
        Stroke::Solid { opacity, .. } => *opacity,
        _ => 1.0,
    }
}

#[cfg(not(feature = "gradients"))]
fn stroke_opacity(_stroke: &Stroke) -> f32 {
    1.0
}

/// Clamps an alpha/opacity value into `0..=1`.
fn clamp_alpha(value: f32) -> f32 {
    if value.is_finite() {
        value.clamp(0.0, 1.0)
    } else {
        1.0
    }
}

/// Quantizes an alpha in `0..=1` to the 8-bit channel.
fn alpha_byte(alpha: f32) -> u8 {
    (clamp_alpha(alpha) * 255.0).round() as u8
}

/// Builds the tiny-skia stroke from a resolved stroke spec.
fn build_stroke(spec: &StrokeSpec, losses: &mut LossReport) -> Option<SkStroke> {
    if !spec.width.is_finite() || spec.width <= 0.0 {
        return None;
    }
    let stroke_dash = spec
        .dash
        .as_ref()
        .and_then(|values| build_dash(values, losses));
    Some(SkStroke {
        width: spec.width as f32,
        miter_limit: spec.miter_limit,
        line_cap: spec.cap,
        line_join: spec.join,
        dash: stroke_dash,
    })
}

fn build_dash(values: &[f64], losses: &mut LossReport) -> Option<StrokeDash> {
    if values.is_empty() {
        return None;
    }
    let mut array: Vec<f32> = Vec::with_capacity(values.len());
    for value in values {
        if !value.is_finite() || *value < 0.0 {
            losses.push(
                "stroke-dash",
                format!("dash entry {value} is not usable; dash array ignored"),
            );
            return None;
        }
        array.push(*value as f32);
    }
    if array.len() % 2 == 1 {
        let duplicate = array.clone();
        array.extend(duplicate);
    }
    match StrokeDash::new(array, 0.0) {
        Some(dash) => Some(dash),
        None => {
            losses.push(
                "stroke-dash",
                "dash array is degenerate; dash array ignored",
            );
            None
        }
    }
}

/// Parses a bare provenance rectangle: numeric geometry plus a hex fill.
fn bare_rect(rect: &BareRect) -> Option<(Path, Color)> {
    let x: f64 = rect.x.trim().parse().ok()?;
    let y: f64 = rect.y.trim().parse().ok()?;
    let width: f64 = rect.width.trim().parse().ok()?;
    let height: f64 = rect.height.trim().parse().ok()?;
    if ![x, y, width, height].iter().all(|value| value.is_finite()) {
        return None;
    }
    let (left, right) = if width < 0.0 {
        (x + width, x)
    } else {
        (x, x + width)
    };
    let (top, bottom) = if height < 0.0 {
        (y + height, y)
    } else {
        (y, y + height)
    };
    let path = geometry::rect_path_f64(left, top, right, bottom)?;
    let color = parse_hex_color(&rect.fill)?;
    Some((path, color))
}

fn parse_hex_color(text: &str) -> Option<Color> {
    let hex = text.trim().strip_prefix('#')?;
    let nibble = |byte: u8| -> Option<u8> {
        match byte {
            b'0'..=b'9' => Some(byte - b'0'),
            b'a'..=b'f' => Some(byte - b'a' + 10),
            b'A'..=b'F' => Some(byte - b'A' + 10),
            _ => None,
        }
    };
    let bytes = hex.as_bytes();
    match bytes.len() {
        3 => {
            let r = nibble(bytes[0])? * 17;
            let g = nibble(bytes[1])? * 17;
            let b = nibble(bytes[2])? * 17;
            Some(Color::new(r, g, b))
        }
        6 => {
            let r = (nibble(bytes[0])? << 4) | nibble(bytes[1])?;
            let g = (nibble(bytes[2])? << 4) | nibble(bytes[3])?;
            let b = (nibble(bytes[4])? << 4) | nibble(bytes[5])?;
            Some(Color::new(r, g, b))
        }
        _ => None,
    }
}
