//! # eikogram-raster — the rasterization lane
//!
//! Projects the Eikogram Drawing Model ([`eikogram::Drawing`]) into the
//! Eikogram Pixel Model ([`eikopixel::Surface`]): one display list in, one
//! decoded RGBA-8 pixel surface out.
//!
//! ```text
//! eikogram format models -> eikogram::Drawing -> eikogram-raster -> eikopixel::Surface
//! ```
//!
//! The rasterizer is the pixel counterpart of a vector serializer: it walks
//! the drawing's display list in order, applying transform groups, state
//! pushes, clips, fills, and strokes with anti-aliased scanline coverage
//! (through the pure-Rust `tiny-skia` engine).
//!
//! ## What is rasterized
//!
//! * **geometry** — rects, rounded rects, ellipses, path geometry (move /
//!   line / cubic / elliptical arc / close), and the native circular arc
//!   family (arc, chord, pie);
//! * **paint** — solid fills and strokes, stroke widths (all [`eikogram::Width`]
//!   forms), caps, joins, miter limits, and dash arrays;
//! * **state** — transform groups, state push/pop, the canvas preamble
//!   anchor, the canvas device-scale mapping, run-local origins and finer
//!   device-scale overrides, run world transforms;
//! * **clipping** — clip rectangles, clip definitions referenced by paint,
//!   per-run clip brackets (including the joined-bracket chain), and clip
//!   resets;
//! * **provenance rectangles** — bare rects with parseable numeric and hex
//!   colour attributes.
//!
//! ## Faithful or loud
//!
//! Anything the drawing carries that is not representable is recorded in the
//! returned [`LossReport`] rather than silently dropped — text runs (glyph
//! rendering is not modelled), embedded images, pattern and hatch fills, and
//! a `ClipFromPath` with no carried geometry. Per the eikogram projection
//! contract, a non-empty report is answered as `Err` (the conversion is
//! refused, never silently lossy).
//!
//! ## Coordinates
//!
//! Drawing geometry is carried in record coordinates: drawing user units
//! multiplied by the canvas device scale (`canvas.scale`). [`RasterOptions`]
//! gives the output pixels per drawing unit; the output surface is
//! `canvas.width * scale` by `canvas.height * scale` pixels.

mod geometry;
mod walk;

use eikogram::{Drawing, LossReport};
use eikopixel::Surface;

/// Options for rasterizing an Eikogram drawing.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct RasterOptions {
    /// Output pixels per drawing unit (canvas user unit). Must be finite and
    /// positive.
    pub scale: f64,
    /// Optional background colour as straight-alpha RGBA; `None` leaves the
    /// surface transparent.
    pub background: Option<[u8; 4]>,
}

impl Default for RasterOptions {
    fn default() -> Self {
        RasterOptions {
            scale: 1.0,
            background: None,
        }
    }
}

impl RasterOptions {
    /// Options at the given pixels-per-drawing-unit scale with a transparent
    /// background.
    #[must_use]
    pub fn new(scale: f64) -> Self {
        RasterOptions {
            scale,
            background: None,
        }
    }

    /// Sets the background to a straight-alpha RGBA colour.
    #[must_use]
    pub fn with_background(mut self, background: [u8; 4]) -> Self {
        self.background = Some(background);
        self
    }
}

/// Rasterizes `drawing` into an RGBA-8 [`Surface`].
///
/// The output surface is `ceil(canvas.width * options.scale)` by
/// `ceil(canvas.height * options.scale)` pixels with stride `width * 4`.
///
/// # Errors
///
/// Returns a [`LossReport`] when the options or canvas cannot produce a
/// surface (`invalid-options`, `invalid-canvas`), or when any item in the
/// drawing cannot be represented faithfully (one entry per loss, e.g. `text`,
/// `image`, `pattern-fill`, `hatch-fill`, `clip-from-path`).
pub fn rasterize(drawing: &Drawing, options: &RasterOptions) -> Result<Surface, LossReport> {
    walk::render(drawing, options)
}
