//! # claricle — the claricle hub
//!
//! The single conversion entry point over the format models and the
//! Eikogram Drawing Model (EKM): conversion is always composition through
//! the super-models (claricle/claricle#125):
//!
//! ```text
//! eikogram-svg -> eikogram -> claricle-emf     (SVG -> EMF)
//! claricle-emf -> eikogram -> eikogram-svg     (EMF -> SVG)
//! eikogram-cgm -> eikogram                     (CGM projection)
//! eikogram-pdf -> eikogram                     (PDF projection)
//! claricle-png <-> eikopixel <-> claricle-dib  (PNG <-> DIB raster lane)
//! ```
//!
//! [`convert`] takes the bytes, the source [`Format`], and the target
//! [`Format`], and answers the converted bytes plus a
//! [`LossReport`] (faithful or loud).
//!
//! ## Format coverage
//!
//! The vector lane composes every implemented pair through the Eikogram
//! Drawing Model ([`ToDrawing`] / [`FromDrawing`]); the raster lane composes
//! through the `eikopixel` pixel surface (`ToSurface` / `FromSurface`).
//!
//! | from \ to | `svg` | `emf` | `cgm` | `pdf` | `ps` | `png` | `dib` |
//! |-----------|-------|-------|-------|-------|------|-------|-------|
//! | `svg`     | —     | YES   | YES   | YES   | —    | —     | —     |
//! | `emf`     | YES   | —     | YES   | YES   | —    | —     | —     |
//! | `cgm`     | YES   | YES   | —     | YES   | —    | —     | —     |
//! | `pdf`     | YES   | YES   | YES   | —     | —    | —     | —     |
//! | `ps`      | —     | —     | —     | —     | —    | —     | —     |
//! | `png`     | —     | —     | —     | —     | —    | —     | YES   |
//! | `dib`     | —     | —     | —     | —     | —    | YES   | —     |
//!
//! * **Vector (`Svg`, `Emf`, `Cgm`, `Pdf`)** — every ordered pair composes
//!   `source -> Drawing -> target`: SVG through the `eikogram-svg`
//!   projection, EMF through `claricle-emf`, CGM through `eikogram-cgm`
//!   0.1.0, and PDF through `eikogram-pdf` 0.1.0 (first page). CGM input
//!   accepts both the binary and the clear-text encodings.
//! * **Raster (`Png`, `Dib`)** — `Png <-> Dib` composes through the
//!   `eikopixel` [`Surface`](eikopixel::Surface) with the projections of the
//!   published `claricle-png` 0.2.0 and `claricle-dib` 0.1.0 crates. Vector
//!   <-> raster pairs (rasterization and tracing) have no projection yet
//!   and answer [`Error::Unsupported`].
//! * **PostScript (`Ps`)** — the published `eikogram-postscript` 0.1.0 crate
//!   ships the lexer, token stream, DSC parser, and serializer, but no
//!   `eikogram` drawing projection; every `Ps` pair answers
//!   [`Error::Unsupported`] until that projection lands.
//! * **QR** — the `eikomatrix` super-model has not landed; the hub exposes
//!   no QR format yet.
//!
//! All implemented pairs are faithful-or-loud: a projection that cannot run
//! without loss answers [`Error::Projection`] carrying the [`LossReport`],
//! never a silent drop. Same-format pairs are not conversions and answer
//! [`Error::Unsupported`].
//!
//! The table marks the pairs wired in the hub; each pair is faithful when
//! the source drawing carries only what the target can express. With the
//! published projections some pairs are loud for ordinary content:
//!
//! * `svg -> cgm` and `svg -> pdf` — the SVG ingest carries device-space
//!   fields and provenance payloads the CGM/PDF lowerings refuse
//!   (`cgm-lower-draw-field`, `run-device-paint`);
//! * `emf -> cgm` — the EMF projection carries stroke line style
//!   (`cgm-lower-line-style`), as does a PDF page with stroke state
//!   (`pdf -> cgm` for stroked content);
//! * `cgm -> pdf` — circles and ellipses lower as cubic Béziers
//!   (`shape-approximated`).

use std::fmt;

use eikopixel::{FromSurface, ToSurface};

pub use eikogram::{Drawing, FromDrawing, LossEntry, LossReport, ToDrawing};
pub use eikogram_svg::eikogram::SvgSource;
pub use eikogram_svg::{Document as SvgDocument, Error as SvgError, Profile as SvgProfile};

/// A supported vector/raster format on the hub's boundary.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum Format {
    Svg,
    Emf,
    Cgm,
    Pdf,
    Ps,
    Png,
    Dib,
}

impl Format {
    /// The format's lower-case name (`svg`, `emf`, `cgm`, `pdf`, `ps`, `png`,
    /// `dib`).
    #[must_use]
    pub fn name(self) -> &'static str {
        match self {
            Format::Svg => "svg",
            Format::Emf => "emf",
            Format::Cgm => "cgm",
            Format::Pdf => "pdf",
            Format::Ps => "ps",
            Format::Png => "png",
            Format::Dib => "dib",
        }
    }

    /// Whether this format is a vector format (it projects to the Eikogram
    /// Drawing Model).
    #[must_use]
    pub fn is_vector(self) -> bool {
        matches!(
            self,
            Format::Svg | Format::Emf | Format::Cgm | Format::Pdf | Format::Ps
        )
    }

    /// Whether this format is a raster format (it projects to the `eikopixel`
    /// pixel surface).
    #[must_use]
    pub fn is_raster(self) -> bool {
        matches!(self, Format::Png | Format::Dib)
    }

    /// Whether the hub wires an eikogram drawing projection for this format.
    #[must_use]
    pub fn has_drawing_projection(self) -> bool {
        matches!(self, Format::Svg | Format::Emf | Format::Cgm | Format::Pdf)
    }

    /// Whether the hub wires an `eikopixel` pixel-surface projection for this
    /// format.
    #[must_use]
    pub fn has_surface_projection(self) -> bool {
        matches!(self, Format::Png | Format::Dib)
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
            Error::Unsupported { from, to } => {
                let reason = if from == to {
                    "source and target are the same format"
                } else if matches!(from, Format::Ps) || matches!(to, Format::Ps) {
                    "the published eikogram-postscript 0.1.0 crate has no eikogram \
                     drawing projection yet"
                } else if from.is_vector() != to.is_vector() {
                    "vector <-> raster conversion has no projection yet (the raster \
                     lane covers png <-> dib through eikopixel)"
                } else {
                    "no projection connects this pair yet"
                };
                write!(
                    f,
                    "conversion {from} -> {to} is not implemented in the claricle hub ({reason})"
                )
            }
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

/// Converts `bytes` from `from` to `to` through the super-models.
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
    if from == to {
        return Err(Error::Unsupported { from, to });
    }
    if from.has_drawing_projection() && to.has_drawing_projection() {
        let drawing = drawing_from(bytes, from)?;
        return drawing_to(&drawing, to);
    }
    if from.has_surface_projection() && to.has_surface_projection() {
        let surface = surface_from(bytes, from)?;
        return surface_to(&surface, to);
    }
    Err(Error::Unsupported { from, to })
}

// ---------------------------------------------------------------------------
// The vector lane: bytes -> Drawing -> bytes.
// ---------------------------------------------------------------------------

/// Decodes `bytes` as `format` and projects it into an Eikogram Drawing
/// through the format model's [`ToDrawing`] impl.
fn drawing_from(bytes: &[u8], format: Format) -> Result<Drawing, Error> {
    match format {
        Format::Svg => {
            let source = std::str::from_utf8(bytes).map_err(|error| Error::Decode {
                format,
                detail: format!("input is not UTF-8: {error}"),
            })?;
            SvgSource::new(source)
                .to_drawing()
                .map_err(|loss| Error::Projection { loss })
        }
        Format::Emf => {
            let document = claricle_emf::parse(bytes, &claricle_emf::ParseLimits::default())
                .map_err(|failure| Error::Decode {
                    format,
                    detail: failure.to_string(),
                })?;
            document
                .to_drawing()
                .map_err(|loss| Error::Projection { loss })
        }
        Format::Cgm => {
            let document = parse_cgm(bytes)?;
            document
                .to_drawing()
                .map_err(|loss| Error::Projection { loss })
        }
        Format::Pdf => {
            let document = eikogram_pdf::parse(bytes).map_err(|error| Error::Decode {
                format,
                detail: error.to_string(),
            })?;
            document
                .to_drawing()
                .map_err(|loss| Error::Projection { loss })
        }
        Format::Ps | Format::Png | Format::Dib => Err(Error::Unsupported {
            from: format,
            to: format,
        }),
    }
}

/// Parses a CGM metafile in either the binary encoding (ISO/IEC 8632-3) or
/// the clear-text encoding (ISO/IEC 8632-4).
fn parse_cgm(bytes: &[u8]) -> Result<eikogram_cgm::Document, Error> {
    let first = bytes
        .iter()
        .copied()
        .find(|byte| !byte.is_ascii_whitespace());
    let looks_clear_text = first.is_some_and(|byte| byte.is_ascii_alphabetic() || byte == b'%');
    if looks_clear_text {
        eikogram_cgm::Document::parse_cleartext(bytes).map_err(|error| Error::Decode {
            format: Format::Cgm,
            detail: error.to_string(),
        })
    } else {
        eikogram_cgm::Document::parse(bytes).map_err(|error| Error::Decode {
            format: Format::Cgm,
            detail: error.to_string(),
        })
    }
}

/// Projects `drawing` into `format` through the target format model's
/// [`FromDrawing`] impl and serializer.
fn drawing_to(drawing: &Drawing, format: Format) -> Result<(Vec<u8>, LossReport), Error> {
    match format {
        Format::Svg => {
            let svg =
                SvgDocument::from_drawing(drawing).map_err(|loss| Error::Projection { loss })?;
            let bytes = eikogram_svg::serialize(&svg, SvgProfile::EmfsvgSvgBuilder).into_bytes();
            Ok((bytes, LossReport::faithful()))
        }
        Format::Emf => {
            let emf = claricle_emf::eikogram::drawing_to_emf(drawing).map_err(|failure| {
                Error::Serialize {
                    format,
                    detail: failure.to_string(),
                }
            })?;
            Ok((emf, LossReport::faithful()))
        }
        Format::Cgm => {
            let document = eikogram_cgm::Document::from_drawing(drawing)
                .map_err(|loss| Error::Projection { loss })?;
            Ok((document.to_bytes().to_vec(), LossReport::faithful()))
        }
        Format::Pdf => {
            let document = eikogram_pdf::Document::from_drawing(drawing)
                .map_err(|loss| Error::Projection { loss })?;
            Ok((eikogram_pdf::to_bytes(&document), LossReport::faithful()))
        }
        Format::Ps | Format::Png | Format::Dib => Err(Error::Unsupported {
            from: format,
            to: format,
        }),
    }
}

// ---------------------------------------------------------------------------
// The raster lane: bytes -> Surface -> bytes.
// ---------------------------------------------------------------------------

/// Decodes `bytes` as `format` and projects it into an `eikopixel` pixel
/// surface through the format model's `ToSurface` impl.
fn surface_from(bytes: &[u8], format: Format) -> Result<eikopixel::Surface, Error> {
    match format {
        Format::Png => {
            let png = claricle_png::Png::decode(bytes).map_err(|error| Error::Decode {
                format,
                detail: error.to_string(),
            })?;
            png.to_surface().map_err(|loss| Error::Projection {
                loss: lift_surface_loss(loss),
            })
        }
        Format::Dib => {
            let image = claricle_dib::DibImage::parse(bytes).map_err(|error| Error::Decode {
                format,
                detail: error.to_string(),
            })?;
            image.to_surface().map_err(|loss| Error::Projection {
                loss: lift_surface_loss(loss),
            })
        }
        Format::Svg | Format::Emf | Format::Cgm | Format::Pdf | Format::Ps => {
            Err(Error::Unsupported {
                from: format,
                to: format,
            })
        }
    }
}

/// Projects `surface` into `format` through the target format model's
/// `FromSurface` impl and serializer.
fn surface_to(
    surface: &eikopixel::Surface,
    format: Format,
) -> Result<(Vec<u8>, LossReport), Error> {
    match format {
        Format::Png => {
            let png =
                claricle_png::Png::from_surface(surface).map_err(|loss| Error::Projection {
                    loss: lift_surface_loss(loss),
                })?;
            Ok((png.serialize(), LossReport::faithful()))
        }
        Format::Dib => {
            let image = claricle_dib::DibImage::from_surface(surface).map_err(|loss| {
                Error::Projection {
                    loss: lift_surface_loss(loss),
                }
            })?;
            Ok((
                claricle_dib::serialize_image(&image),
                LossReport::faithful(),
            ))
        }
        Format::Svg | Format::Emf | Format::Cgm | Format::Pdf | Format::Ps => {
            Err(Error::Unsupported {
                from: format,
                to: format,
            })
        }
    }
}

/// Lifts an `eikopixel::LossReport` into the hub's [`LossReport`], one
/// `surface-projection` entry per recorded loss.
fn lift_surface_loss(loss: eikopixel::LossReport) -> LossReport {
    let mut report = LossReport::faithful();
    for message in loss.into_losses() {
        report.push("surface-projection", message);
    }
    report
}
