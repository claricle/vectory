//! # eikogram — the Vector Image Model (VIM)
//!
//! The format-neutral vector drawing super-model (eikogram/eikogram-svg-ruby#102): one
//! internal model for DRAWING semantics, of which file formats are encodings.
//! SVG is one serialization of it (the `eikogram` projection in the
//! `eikogram-svg` SVG model); EMF is another encoding (the emf workspace's
//! projection); pixel rasterization is a third lane.
//!
//! ## The projection contract
//!
//! Format models implement [`ToDrawing`] / [`FromDrawing`] in their own
//! `eikogram.rs` module, and every projection carries a [`LossReport`]
//! (faithful or loud). The hub composes `format -> drawing -> format`.
//!
//! ## What the VIM holds
//!
//! Format-free drawing semantics only — no EMF record names, no SVG element
//! names, no PS operators:
//!
//! * **canvas state** — output dimensions, the preamble anchor applied to all
//!   content, and transform groups opened/closed around content;
//! * **geometry** — paths (move/line/cubic arc segments over f64 points,
//!   y-down document pixels), rects, rounded rects, ellipses;
//! * **painting** — fills (solid/none/pattern/hatch references), strokes
//!   (resolved width, dash, caps, joins, miter limit), clip references. The
//!   `gradients` feature adds linear and radial gradient fills with
//!   colour+alpha stops and the opacity fields on the fill, stroke, and run
//!   paint (eikogram/eikogram-svg-ruby#178);
//! * **text runs** — resolved placement, font identity, anchors, content;
//! * **raster references** — embedded images as opaque payload handles (the
//!   pixel data itself belongs to the raster side, claricle/emf#89).
//!
//! ## Determinism as a design property
//!
//! The parity gate compares FINAL serialized bytes, so the VIM carries
//! everything the serializers need and nothing format-specific:
//!
//! * every coordinate is already in output space (the producing transformer
//!   applies its device/viewport mapping before constructing geometry);
//! * paint carries resolved values (a stroke width is either the literal
//!   one-pixel form or a scaled number — never "depends on the source
//!   units");
//! * identifiers (clip defs, pattern defs) are carried as values so a
//!   producing transformer can reproduce its reference ID stream exactly;
//! * geometry carries its linear join style (tuple vs sequence) because the
//!   two authoring families serialize differently.
//!
//! ## Arrangements
//!
//! A drawn shape's paint attaches to its geometry in an authoring-specific
//! arrangement (a filled region outlines differently than a stroked contour,
//! and a deferred path paints when its closing action lands). The VIM carries
//! that arrangement as an enum value so a serializer needs no format
//! knowledge to emit — see [`paint::Arrangement`].
//!
//! ## The rasterization lane
//!
//! The optional `raster` feature carries the eikogram -> eikopixel
//! projection: [`raster::rasterize`] turns a [`Drawing`] into an
//! `eikopixel::Surface`. The feature is off by default so model-only
//! consumers keep the crate's zero-dependency footprint.
//!
//! The optional `gradients` feature carries the gradient/alpha paint
//! vocabulary: the `Gradient*` types, `FillStyle::Gradient`, and the
//! opacity fields on [`Fill`], [`Stroke`], and [`PathPaint`]. It is
//! off by default because the published format crates match the 0.1.x
//! vocabulary exhaustively; with the feature off the public types, variants,
//! fields, and behaviour are exactly those of `eikogram` 0.1.x.
//!
//! ## Boundaries
//!
//! Pure data; deterministic construction; zero format concepts. EMF mapping
//! lives in the emf workspace; SVG projection lives in the `eikogram-svg`
//! crate; this crate serializes nothing.

pub mod drawing;
pub mod geometry;
pub mod paint;
pub mod projection;
pub mod raster;
pub mod text;

pub use drawing::{
    ArcForm, ArcKind, BareRect, Canvas, ClipDef, ClipShape, DevicePoint, DeviceRect, Draw,
    DrawBody, Drawing, FigurePaint, HatchPatternDef, ImageArrangement, ImageDraw, Item, PathDraw,
    PathProgram, Preamble, Provenance, RasterPatternDef, ShapeDraw, ShapeKind,
};
pub use geometry::{CoordJoin, Matrix, PathGeometry, Segment};
pub use paint::{
    Arrangement, Color, Dash, DeviceBrush, DevicePaint, DevicePen, Fill, FillStyle, HatchStyle,
    LineCap, LineJoin, PathPaint, Stroke, Width,
};
#[cfg(feature = "gradients")]
pub use paint::{
    Gradient, GradientKind, GradientPoint, GradientSpread, GradientStop, GradientUnits,
};
pub use projection::{FromDrawing, LossEntry, LossReport, ToDrawing};
#[cfg(feature = "raster")]
pub use raster::{rasterize, RasterOptions};
pub use raster::{Raster, RasterFormat};
pub use text::{BaselineMode, TextAnchor, TextDraw, TextNative, TextRun};
