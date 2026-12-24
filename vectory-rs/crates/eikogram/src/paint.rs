//! Painting vocabulary: fills, strokes, hatch fills, resolved device paint,
//! and the arrangement a drawn shape's paint attaches to its geometry with.
//!
//! The gradient/alpha additions — the `Gradient` family,
//! `FillStyle::Gradient`, and the opacity fields on [`Fill`], [`Stroke`],
//! and [`PathPaint`] — live behind the `gradients` feature
//! (eikogram/eikogram-svg-ruby#178). With the feature off the vocabulary is
//! exactly the 0.1.x one the published format crates match exhaustively.
#![allow(dead_code)]

use crate::drawing::DevicePoint;
#[cfg(feature = "gradients")]
use crate::geometry::Matrix;

/// An opaque sRGB colour carried channel-wise. Alpha is carried by the paint
/// (the fill's, stroke's, or gradient stop's opacity), never by the colour.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Color {
    pub red: u8,
    pub green: u8,
    pub blue: u8,
}

impl Color {
    #[must_use]
    pub const fn new(red: u8, green: u8, blue: u8) -> Self {
        Color { red, green, blue }
    }

    #[must_use]
    pub const fn black() -> Self {
        Color::new(0, 0, 0)
    }

    #[must_use]
    pub const fn white() -> Self {
        Color::new(255, 255, 255)
    }
}

/// A hatch pattern's line layout (six reference cross-hatch families).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum HatchStyle {
    Horizontal,
    Vertical,
    ForwardDiagonal,
    BackDiagonal,
    Cross,
    DiagonalCross,
}

#[cfg(feature = "gradients")]
/// A 2D point in a gradient's coordinate space (units carried by the
/// gradient, see [`GradientUnits`]).
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct GradientPoint {
    pub x: f64,
    pub y: f64,
}

#[cfg(feature = "gradients")]
impl GradientPoint {
    #[must_use]
    pub const fn new(x: f64, y: f64) -> Self {
        GradientPoint { x, y }
    }
}

#[cfg(feature = "gradients")]
/// One gradient colour stop: a position along the gradient (`0.0..=1.0`) and
/// the stop's colour with its alpha (`0.0..=1.0`, `1.0` fully opaque).
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct GradientStop {
    pub offset: f64,
    pub color: Color,
    pub alpha: f32,
}

#[cfg(feature = "gradients")]
impl GradientStop {
    /// An opaque stop at the given offset.
    #[must_use]
    pub const fn opaque(offset: f64, color: Color) -> Self {
        GradientStop {
            offset,
            color,
            alpha: 1.0,
        }
    }

    /// A stop at the given offset, colour, and alpha.
    #[must_use]
    pub const fn new(offset: f64, color: Color, alpha: f32) -> Self {
        GradientStop {
            offset,
            color,
            alpha,
        }
    }
}

#[cfg(feature = "gradients")]
/// The coordinate space a gradient's geometry is expressed in.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum GradientUnits {
    /// Fractions of the painted shape's bounding box (`0.0..=1.0` spans the
    /// box on each axis).
    ObjectBoundingBox,
    /// Drawing user-space units.
    UserSpaceOnUse,
}

#[cfg(feature = "gradients")]
/// How a gradient behaves outside the span of its geometry.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum GradientSpread {
    /// Hold the end stop colours beyond the span.
    Pad,
    /// Mirror the gradient beyond the span.
    Reflect,
    /// Tile the gradient beyond the span.
    Repeat,
}

#[cfg(feature = "gradients")]
/// A gradient's geometry: a linear axis or a radial circle (with an optional
/// focal circle, giving a two-circle radial gradient).
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum GradientKind {
    /// A linear gradient from `start` to `end`.
    Linear {
        start: GradientPoint,
        end: GradientPoint,
    },
    /// A radial gradient from the inner circle (the focal circle: `focal`
    /// point, `focal_radius`; absent means the centre point with zero
    /// radius) to the outer circle (`center`, `radius`).
    Radial {
        center: GradientPoint,
        radius: f64,
        focal: Option<GradientPoint>,
        focal_radius: Option<f64>,
    },
}

#[cfg(feature = "gradients")]
/// A gradient fill: the geometry, the coordinate units, the spread rule, an
/// optional coordinate transform, and the ordered colour stops.
#[derive(Clone, Debug, PartialEq)]
pub struct Gradient {
    pub kind: GradientKind,
    pub units: GradientUnits,
    pub spread: GradientSpread,
    /// A coordinate transform applied to the gradient's geometry (the
    /// producing transformer's resolved matrix, when one is carried).
    pub transform: Option<Matrix>,
    /// The ordered colour stops; the paint interpolates between them.
    pub stops: Vec<GradientStop>,
}

#[cfg(feature = "gradients")]
impl Gradient {
    /// A linear gradient in the default units (`ObjectBoundingBox`) with the
    /// given axis and stops.
    #[must_use]
    pub fn linear(start: GradientPoint, end: GradientPoint, stops: Vec<GradientStop>) -> Self {
        Gradient {
            kind: GradientKind::Linear { start, end },
            units: GradientUnits::ObjectBoundingBox,
            spread: GradientSpread::Pad,
            transform: None,
            stops,
        }
    }

    /// A radial gradient in the default units (`ObjectBoundingBox`) with the
    /// given outer circle and stops.
    #[must_use]
    pub fn radial(center: GradientPoint, radius: f64, stops: Vec<GradientStop>) -> Self {
        Gradient {
            kind: GradientKind::Radial {
                center,
                radius,
                focal: None,
                focal_radius: None,
            },
            units: GradientUnits::ObjectBoundingBox,
            spread: GradientSpread::Pad,
            transform: None,
            stops,
        }
    }
}

/// A fill: no paint, a solid colour, a gradient, or a reference to a defined
/// pattern.
#[derive(Clone, Debug, PartialEq)]
pub enum FillStyle {
    None,
    Solid {
        color: Color,
    },
    /// Fill through a defined raster pattern (`url(#id)` in reference
    /// emission — the id is carried, the `url(#…)` form is the serializer's).
    PatternRef {
        id: String,
    },
    /// Fill through a defined hatch pattern (pattern-reference fills in the
    /// attr-map authoring family).
    HatchRef {
        id: String,
    },
    /// Fill with a linear or radial gradient.
    #[cfg(feature = "gradients")]
    Gradient(Gradient),
}

/// A fill: the paint style plus its opacity. The opacity multiplies the
/// style's own alpha (a gradient's stop alpha, or a solid colour's implicit
/// opaque alpha); `1.0` is fully opaque, the default. It exists only with the
/// `gradients` feature.
#[derive(Clone, Debug, PartialEq)]
pub struct Fill {
    pub style: FillStyle,
    /// The fill's opacity in `0.0..=1.0` (`gradients` feature).
    #[cfg(feature = "gradients")]
    pub opacity: f32,
}

impl Fill {
    /// The default opacity for a fully opaque fill.
    #[cfg(feature = "gradients")]
    pub const OPAQUE: f32 = 1.0;

    #[must_use]
    pub fn none() -> Self {
        Fill {
            style: FillStyle::None,
            #[cfg(feature = "gradients")]
            opacity: 1.0,
        }
    }

    #[must_use]
    pub fn solid(color: Color) -> Self {
        Fill {
            style: FillStyle::Solid { color },
            #[cfg(feature = "gradients")]
            opacity: 1.0,
        }
    }

    /// A fill through a linear or radial gradient (`gradients` feature).
    #[cfg(feature = "gradients")]
    #[must_use]
    pub fn gradient(gradient: Gradient) -> Self {
        Fill {
            style: FillStyle::Gradient(gradient),
            opacity: 1.0,
        }
    }

    /// Returns the fill with the given opacity (`0.0..=1.0`).
    #[cfg(feature = "gradients")]
    #[must_use]
    pub fn with_opacity(mut self, opacity: f32) -> Self {
        self.opacity = opacity;
        self
    }
}

/// A resolved stroke width. Reference authoring resolves the width to either
/// the literal one-pixel form or a scaled number at paint time; the choice is
/// carried because it changes the emitted text.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Width {
    /// The literal one-pixel width.
    OnePixel,
    /// The legacy numeric one form (a round-trip provenance variant).
    OneLegacy,
    /// A scaled width in output units.
    Scaled(f64),
    /// A raw count width (the attribute-map family's unscaled integer).
    Count(i64),
    /// The zero width emitted for the doubly-unpainted quirk.
    Zero,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum LineCap {
    Round,
    Square,
    Butt,
}

#[derive(Clone, Debug, PartialEq)]
pub enum LineJoin {
    Round,
    Bevel,
    Miter { limit: f64 },
}

/// A resolved dash pattern in output units (each entry is a scaled length).
#[derive(Clone, Debug, PartialEq)]
pub struct Dash(pub Vec<f64>);

/// A stroke, resolved by the producing transformer. The reference authoring
/// resolves the null-pen quirk against the fill at paint time, so the two
/// fallback forms are carried as resolved variants.
#[derive(Clone, Debug, PartialEq)]
pub enum Stroke {
    /// A painted stroke: colour, resolved width, and the line-style extras
    /// in their attachment order (dash, cap, join). With the `gradients`
    /// feature it also carries the stroke's opacity (`0.0..=1.0`, `1.0`
    /// fully opaque).
    Solid {
        color: Color,
        width: Width,
        dash: Option<Dash>,
        cap: Option<LineCap>,
        join: Option<LineJoin>,
        /// The stroke's opacity in `0.0..=1.0` (`gradients` feature).
        #[cfg(feature = "gradients")]
        opacity: f32,
    },
    /// The doubly-unpainted quirk: stroke suppressed with a zero width.
    NoneWithZeroWidth,
    /// The unpainted-pen quirk: the stroke falls back to the fill colour at
    /// the one-pixel form (the colour is carried resolved).
    FromFill { color: Color },
}

/// The paint attached to a drawn shape: fill, stroke, and an optional clip
/// reference (a [`crate::Item::DefineClip`] id). With the `gradients`
/// feature it also carries the run's overall opacity.
#[derive(Clone, Debug, PartialEq)]
#[cfg_attr(not(feature = "gradients"), derive(Default))]
pub struct PathPaint {
    pub fill: Option<Fill>,
    pub stroke: Option<Stroke>,
    pub clip: Option<u32>,
    /// The stroke fell back to the fill colour (the unpainted-pen quirk that
    /// strokes with the fill colour at one pixel). Carried resolved: when
    /// set, the stroke colour is the fill colour and the width is the
    /// one-pixel form.
    pub stroke_from_fill: bool,
    /// The run's overall opacity (`0.0..=1.0`, `1.0` fully opaque, the
    /// default), applied to the painted fill and stroke as one layer
    /// (multiplied with the paint's own opacity). Exists only with the
    /// `gradients` feature.
    #[cfg(feature = "gradients")]
    pub opacity: f32,
}

/// The manual default: the opacity-carrying shape defaults to fully opaque.
#[cfg(feature = "gradients")]
impl Default for PathPaint {
    fn default() -> Self {
        PathPaint {
            fill: None,
            stroke: None,
            clip: None,
            stroke_from_fill: false,
            opacity: 1.0,
        }
    }
}

#[cfg(feature = "gradients")]
impl PathPaint {
    /// The default opacity for a fully opaque run.
    pub const OPAQUE: f32 = 1.0;
}

/// The resolved device paint a drawn run selects. Every value is final:
/// the producing transformer resolved units, origin shifts, and style bits,
/// so a lowering emits them as the run's selected state without further
/// arithmetic. The pen and brush are both always carried for a run that
/// selects state (a null pen or brush carries the null form); the miter
/// limit rides along when the run sets one.
#[derive(Clone, Debug, PartialEq, Default)]
pub struct DevicePaint {
    pub pen: Option<DevicePen>,
    pub brush: Option<DeviceBrush>,
    /// The miter limit value the run sets, in its wire form.
    pub miter_limit: Option<f32>,
}

/// A resolved device pen: the style bits, the width in device units, and
/// the colour (a null pen carries the null colour form).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct DevicePen {
    pub style: u32,
    pub width: DevicePoint,
    pub color: Color,
}

/// The resolved device brush: a solid (or null) colour form, or a reference
/// to a defined raster pattern the run selects (definitions keep their
/// handles; a referenced brush is not deleted with the run).
#[derive(Clone, Debug, PartialEq)]
pub enum DeviceBrush {
    Solid { style: u32, color: Color },
    Pattern { id: String },
}

/// How a drawn shape's paint attaches to its geometry. Each value is a
/// distinct authoring family with its own attachment order and tag-closing
/// form; the enum carries the family so serializers need no format or record
/// knowledge.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Arrangement {
    /// A closed region painted stroke-first (filled contour authoring).
    RegionStrokeFirst,
    /// A closed region painted fill-first (multi-region authoring).
    RegionFillFirst,
    /// An open contour painted stroke-only, with an explicit unfilled
    /// fallback; `true` adds the leading-space variant of the fallback.
    ContourOpen { leading_fill_space: bool },
    /// A deferred path: geometry accumulates, paint lands at the closing
    /// action (fill-first when both paints are present).
    DeferredPath,
    /// A closed form painted stroke-then-fill with the wide tag close.
    FormClosed,
    /// The attribute-map family: fill, stroke extras, then geometry last.
    AttrMap,
    /// A solid-filled rectangle expressed as a path, style-attribute first.
    SolidRectFill,
    /// The bare shape emission: geometry verbatim from provenance values,
    /// single colour fill, no stroke, no trailing newline.
    BareShape,
}

/// The feature-independent vocabulary: the default paint and the
/// constructors shared with the 0.1.x API.
#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn path_paint_default_is_empty() {
        let paint = PathPaint::default();
        assert!(paint.fill.is_none());
        assert!(paint.stroke.is_none());
        assert!(paint.clip.is_none());
        assert!(!paint.stroke_from_fill);
        assert_eq!(Fill::none().style, FillStyle::None);
        assert_eq!(
            Fill::solid(Color::new(1, 2, 3)).style,
            FillStyle::Solid {
                color: Color::new(1, 2, 3)
            }
        );
    }
}

/// The gradient/alpha vocabulary (`gradients` feature).
#[cfg(all(test, feature = "gradients"))]
mod gradient_tests {
    use super::*;

    const RED: Color = Color::new(255, 0, 0);
    const BLUE: Color = Color::new(0, 0, 255);

    #[test]
    fn solid_fill_is_opaque_by_default() {
        let fill = Fill::solid(RED);
        assert_eq!(fill.opacity, 1.0);
        assert_eq!(fill.style, FillStyle::Solid { color: RED });
        assert_eq!(Fill::none().opacity, 1.0);
    }

    #[test]
    fn fill_opacity_builder() {
        let fill = Fill::solid(RED).with_opacity(0.5);
        assert_eq!(fill.opacity, 0.5);
        assert_eq!(fill.style, FillStyle::Solid { color: RED });
    }

    #[test]
    fn linear_gradient_carries_stops_with_alpha_and_defaults() {
        let gradient = Gradient::linear(
            GradientPoint::new(0.0, 0.0),
            GradientPoint::new(1.0, 0.0),
            vec![
                GradientStop::opaque(0.0, RED),
                GradientStop::new(1.0, BLUE, 0.25),
            ],
        );
        assert_eq!(
            gradient.kind,
            GradientKind::Linear {
                start: GradientPoint::new(0.0, 0.0),
                end: GradientPoint::new(1.0, 0.0),
            }
        );
        assert_eq!(gradient.units, GradientUnits::ObjectBoundingBox);
        assert_eq!(gradient.spread, GradientSpread::Pad);
        assert_eq!(gradient.transform, None);
        assert_eq!(gradient.stops.len(), 2);
        assert_eq!(gradient.stops[0].color, RED);
        assert_eq!(gradient.stops[0].alpha, 1.0);
        assert_eq!(gradient.stops[1].color, BLUE);
        assert_eq!(gradient.stops[1].alpha, 0.25);
        assert_eq!(
            Fill::gradient(gradient.clone()).style,
            FillStyle::Gradient(gradient)
        );
    }

    #[test]
    fn radial_gradient_keeps_its_optional_focal_circle() {
        let mut gradient = Gradient::radial(
            GradientPoint::new(0.5, 0.5),
            0.5,
            vec![
                GradientStop::opaque(0.0, RED),
                GradientStop::opaque(1.0, BLUE),
            ],
        );
        assert_eq!(
            gradient.kind,
            GradientKind::Radial {
                center: GradientPoint::new(0.5, 0.5),
                radius: 0.5,
                focal: None,
                focal_radius: None,
            }
        );
        gradient.kind = GradientKind::Radial {
            center: GradientPoint::new(0.5, 0.5),
            radius: 0.5,
            focal: Some(GradientPoint::new(0.25, 0.25)),
            focal_radius: Some(0.1),
        };
        assert_eq!(
            gradient.kind,
            GradientKind::Radial {
                center: GradientPoint::new(0.5, 0.5),
                radius: 0.5,
                focal: Some(GradientPoint::new(0.25, 0.25)),
                focal_radius: Some(0.1),
            }
        );
    }

    #[test]
    fn path_paint_default_is_fully_opaque() {
        let paint = PathPaint::default();
        assert!(paint.fill.is_none());
        assert!(paint.stroke.is_none());
        assert!(paint.clip.is_none());
        assert!(!paint.stroke_from_fill);
        assert_eq!(paint.opacity, 1.0);
        assert_eq!(PathPaint::OPAQUE, 1.0);
    }

    #[test]
    fn stroke_solid_carries_its_opacity() {
        let stroke = Stroke::Solid {
            color: RED,
            width: Width::Scaled(2.0),
            dash: None,
            cap: None,
            join: None,
            opacity: 0.5,
        };
        match stroke {
            Stroke::Solid { opacity, .. } => assert_eq!(opacity, 0.5),
            other => panic!("expected a solid stroke, got {other:?}"),
        }
    }
}
