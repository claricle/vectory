//! Raster references and the rasterization lane.
//!
//! The VIM carries embedded images as opaque [`Raster`] payload handles:
//! pixel data itself belongs to the raster side (claricle/emf#89), so the
//! model carries only the resolved payload plus its wire format.
//!
//! The optional `raster` feature adds the rasterization lane — the
//! eikogram -> eikopixel projection: [`rasterize`] turns a [`Drawing`] into
//! an `eikopixel::Surface` with a pure-Rust anti-aliased scanline engine
//! (`tiny-skia`). The feature is off by default so model-only consumers keep
//! the crate's zero-dependency footprint.
#![allow(dead_code)]

#[cfg(feature = "raster")]
mod geometry;
#[cfg(feature = "raster")]
mod walk;

#[cfg(feature = "raster")]
use crate::{Drawing, LossReport};
#[cfg(feature = "raster")]
use eikopixel::Surface;

/// The payload format of a raster reference. JPEG carries whether its payload
/// was zero-padded to a triple boundary (a reference-emission quirk that
/// changes the encoded form; the producing transformer resolves it).
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum RasterFormat {
    Png,
    Jpeg { zero_padded: bool },
}

/// An embedded raster payload: opaque bytes plus their format.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Raster {
    pub format: RasterFormat,
    pub payload: Vec<u8>,
}

/// Options for rasterizing an Eikogram drawing.
#[cfg(feature = "raster")]
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct RasterOptions {
    /// Output pixels per drawing unit (canvas user unit). Must be finite and
    /// positive.
    pub scale: f64,
    /// Optional background colour as straight-alpha RGBA; `None` leaves the
    /// surface transparent.
    pub background: Option<[u8; 4]>,
}

#[cfg(feature = "raster")]
impl Default for RasterOptions {
    fn default() -> Self {
        RasterOptions {
            scale: 1.0,
            background: None,
        }
    }
}

#[cfg(feature = "raster")]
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

/// Rasterizes `drawing` into an RGBA-8 [`eikopixel::Surface`].
///
/// The output surface is `ceil(canvas.width * options.scale)` by
/// `ceil(canvas.height * options.scale)` pixels with stride `width * 4`.
///
/// The rasterizer walks the drawing's display list in order, applying
/// transform groups, state pushes, clips, fills, and strokes:
///
/// * **geometry** — rects, rounded rects, ellipses, path geometry (move /
///   line / cubic / elliptical arc / close), and the native circular arc
///   family (arc, chord, pie);
/// * **paint** — solid fills and strokes, stroke widths (all [`crate::Width`]
///   forms), caps, joins, miter limits, and dash arrays, from either the
///   normalized [`crate::PathPaint`] or the resolved [`crate::DevicePaint`];
/// * **state** — transform groups, state push/pop, the canvas preamble
///   anchor, the canvas device-scale mapping, run-local origins and finer
///   device-scale overrides, run world transforms;
/// * **clipping** — clip rectangles, clip definitions referenced by paint,
///   per-run clip brackets (including the joined-bracket chain), and clip
///   resets;
/// * **provenance rectangles** — bare rects with parseable numeric and hex
///   colour attributes.
///
/// Anything the drawing carries that is not representable is recorded in the
/// returned [`LossReport`] rather than silently dropped — text runs, embedded
/// images, pattern and hatch fills, and a `ClipFromPath` with no carried
/// geometry. Per the eikogram projection contract, a non-empty report is
/// answered as `Err` (faithful or loud).
///
/// # Errors
///
/// Returns a [`LossReport`] when the options or canvas cannot produce a
/// surface (`invalid-options`, `invalid-canvas`), or when any item in the
/// drawing cannot be represented faithfully (one entry per loss, e.g. `text`,
/// `image`, `pattern-fill`, `hatch-fill`, `clip-from-path`).
#[cfg(feature = "raster")]
pub fn rasterize(drawing: &Drawing, options: &RasterOptions) -> Result<Surface, LossReport> {
    walk::render(drawing, options)
}
