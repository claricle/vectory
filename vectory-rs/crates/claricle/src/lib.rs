//! # claricle — the claricle hub
//!
//! The single conversion entry point over the format models and the
//! Eikogram Drawing Model (EKM): conversion is always composition through
//! the super-model (claricle/claricle#125):
//!
//! ```text
//! eikogram-svg -> eikogram -> claricle-emf     (SVG -> EMF)
//! claricle-emf -> eikogram -> eikogram-svg     (EMF -> SVG)
//! ```
//!
//! [`convert`] takes the bytes, the source [`Format`], and the target
//! [`Format`], and answers the converted bytes plus a
//! [`LossReport`] (faithful or loud).
//!
//! ## Format coverage
//!
//! Implemented today: `Svg <-> Emf`, composed through the Eikogram Drawing
//! Model with the EMF projection owned by `claricle-emf` (its `eikogram`
//! module: `ToDrawing` / `FromDrawing` for the EMF `Document`). Every other
//! pair answers a clear [`Error::Unsupported`]. Raster output (`Png`, `Dib`
//! through `eikopixel`) is a later lane.

use std::fmt;

pub use eikogram::{Drawing, FromDrawing, LossEntry, LossReport, ToDrawing};
pub use eikogram_svg::eikogram::SvgSource;
pub use eikogram_svg::{Document as SvgDocument, Error as SvgError, Profile as SvgProfile};

/// A supported vector/raster format on the hub's boundary.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum Format {
    Svg,
    Emf,
    Png,
    Dib,
}

impl Format {
    /// The format's lower-case name (`svg`, `emf`, `png`, `dib`).
    #[must_use]
    pub fn name(self) -> &'static str {
        match self {
            Format::Svg => "svg",
            Format::Emf => "emf",
            Format::Png => "png",
            Format::Dib => "dib",
        }
    }
}

impl fmt::Display for Format {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(self.name())
    }
}

/// The hub's conversion failure.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Error {
    /// No conversion is implemented for this pair yet.
    Unsupported { from: Format, to: Format },
    /// The input bytes could not be decoded as the source format.
    Decode { format: Format, detail: String },
    /// A super-model projection failed (the report says why).
    Projection { loss: LossReport },
    /// The target format serializer refused the projected drawing.
    Serialize { format: Format, detail: String },
}

impl fmt::Display for Error {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Error::Unsupported { from, to } => write!(
                f,
                "conversion {from} -> {to} is not implemented in the claricle hub \
                 (the eikopixel raster lane for PNG/DIB is a later lane)"
            ),
            Error::Decode { format, detail } => {
                write!(f, "cannot decode {format} input: {detail}")
            }
            Error::Projection { loss } => write!(f, "projection failed: {loss}"),
            Error::Serialize { format, detail } => {
                write!(f, "cannot serialize {format} output: {detail}")
            }
        }
    }
}

impl std::error::Error for Error {}

/// Converts `bytes` from `from` to `to` through the Eikogram Drawing Model.
///
/// Returns the converted bytes and the projection's [`LossReport`]
/// (faithful when nothing was lost).
///
/// # Errors
///
/// Returns [`Error::Unsupported`] for a pair the hub does not implement
/// yet, [`Error::Decode`] when the source bytes are not valid input for
/// the source format, [`Error::Projection`] when a projection fails, and
/// [`Error::Serialize`] when the target serializer refuses the drawing.
pub fn convert(bytes: &[u8], from: Format, to: Format) -> Result<(Vec<u8>, LossReport), Error> {
    match (from, to) {
        (Format::Svg, Format::Emf) => svg_to_emf(bytes),
        (Format::Emf, Format::Svg) => emf_to_svg(bytes),
        _ => Err(Error::Unsupported { from, to }),
    }
}

/// SVG bytes -> Drawing (the eikogram-svg `ToDrawing` projection) -> EMF
/// bytes (the claricle-emf eikogram lowering).
fn svg_to_emf(bytes: &[u8]) -> Result<(Vec<u8>, LossReport), Error> {
    let source = std::str::from_utf8(bytes).map_err(|error| Error::Decode {
        format: Format::Svg,
        detail: format!("input is not UTF-8: {error}"),
    })?;
    let drawing = SvgSource::new(source)
        .to_drawing()
        .map_err(|loss| Error::Projection { loss })?;
    let emf =
        claricle_emf::eikogram::drawing_to_emf(&drawing).map_err(|failure| Error::Serialize {
            format: Format::Emf,
            detail: failure.to_string(),
        })?;
    Ok((emf, LossReport::faithful()))
}

/// EMF bytes -> Drawing (the claricle-emf `ToDrawing` projection) -> SVG
/// bytes (the eikogram-svg `FromDrawing` projection and its EmfsvgSvgBuilder
/// profile).
fn emf_to_svg(bytes: &[u8]) -> Result<(Vec<u8>, LossReport), Error> {
    let document =
        claricle_emf::parse(bytes, &claricle_emf::ParseLimits::default()).map_err(|failure| {
            Error::Decode {
                format: Format::Emf,
                detail: failure.to_string(),
            }
        })?;
    let drawing = document
        .to_drawing()
        .map_err(|loss| Error::Projection { loss })?;
    let svg = SvgDocument::from_drawing(&drawing).map_err(|loss| Error::Projection { loss })?;
    let bytes = eikogram_svg::serialize(&svg, SvgProfile::EmfsvgSvgBuilder).into_bytes();
    Ok((bytes, LossReport::faithful()))
}
