//! The hub's conversion entry point: the vector matrix through the Eikogram
//! Drawing Model (SVG, EMF, CGM, PDF, PS), the PNG <-> DIB raster lane through
//! the `eikopixel` pixel surface, the QR lane through the `eikomatrix`
//! matrix-symbol super-model, and the clear unsupported-pair errors.

use claricle::{convert, Error, Format, LossReport};
use eikomatrix_qr::{encode, from_surface, PngOptions, QrMatrix};
use eikopixel::ToSurface;

const SIMPLE_SVG: &str = concat!(
    "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"10\" height=\"10\">",
    "<rect x=\"1\" y=\"1\" width=\"4\" height=\"4\" fill=\"#ff0000\"/>",
    "</svg>"
);

/// A CGM clear-text metafile (ISO/IEC 8632-4) exercising the drawing
/// vocabulary: polyline, polygon, rectangle, circle, and the paint state.
const CLEAR_TEXT_CGM: &str = r#"
% a hand-written clear-text metafile %
begmf 'sample';
mfversion 1;
colourprecision 8;
vdctype INTEGER;
integerprecision 16;
indexprecision 16;
realprec FIXED 16 16;
begpic "P";
colrmode DIRECT;
vdcext (0,0) (200,100);
linewidthmode ABSOLUTE;
edgewidthmode ABSOLUTE;
begpicbody;
linecolour 255,0,0;
linewidth 3;
linetype 1;
line (10,10) (50,10) (50,40);
polygon (20,10),(60,10),(60,50),(20,50);
interiorstyle SOLID;
fillcolour 0 255 0;
edgevis ON;
edgecolour 0,0,255;
edgewidth 2;
edgetype 1;
rect 100 20 160 70;
circle (100,50) 10;
endpic;
endmf;
"#;

/// A faithful PostScript page: a red-filled rectangle on a 100 x 100 page.
/// The page projection carries the fill paint and path without loss.
const SIMPLE_PS: &str = concat!(
    "%!PS-Adobe-3.0\n",
    "%%BoundingBox: 0 0 100 100\n",
    "0.8 0 0 setrgbcolor\n",
    "newpath 10 20 moveto 40 20 lineto 40 50 lineto 10 50 lineto closepath fill\n",
    "showpage\n",
);

/// A lossy PostScript page: `shfill` has no drawing-model form, so the
/// projection answers a loud loss report (`operator-unsupported`).
const LOSSY_PS: &str = concat!(
    "%!PS-Adobe-3.0\n",
    "%%BoundingBox: 0 0 100 100\n",
    "0 0 100 100 shfill\n",
    "showpage\n",
);

// ---------------------------------------------------------------------------
// A byte-exact binary CGM fixture builder (ISO/IEC 8632-3 short-form
// elements), used to mint a clean drawing source for the vector matrix.
// ---------------------------------------------------------------------------

fn short(class: u8, id: u8, params: &[u8]) -> Vec<u8> {
    let header = ((u16::from(class)) << 12) | ((u16::from(id) & 0x7F) << 5) | params.len() as u16;
    let mut out = header.to_be_bytes().to_vec();
    out.extend_from_slice(params);
    if params.len() % 2 == 1 {
        out.push(0);
    }
    out
}

fn cat(parts: &[Vec<u8>]) -> Vec<u8> {
    let mut out = Vec::new();
    for part in parts {
        out.extend_from_slice(part);
    }
    out
}

fn i16s(values: &[i64]) -> Vec<u8> {
    let mut out = Vec::new();
    for value in values {
        out.extend_from_slice(&(*value as i16).to_be_bytes());
    }
    out
}

fn cgm_string(value: &str) -> Vec<u8> {
    let mut out = vec![value.len() as u8];
    out.extend_from_slice(value.as_bytes());
    out
}

/// A minimal CGM metafile drawing one green-filled polygon: no stroke, so
/// the drawing lowers cleanly to every vector target.
fn cgm_fill_fixture() -> Vec<u8> {
    cat(&[
        short(0, 1, &cgm_string("fixture")),   // BEGIN METAFILE
        short(1, 1, &i16s(&[1])),              // METAFILE VERSION 1
        short(0, 3, &cgm_string("P")),         // BEGIN PICTURE
        short(2, 2, &i16s(&[1])),              // COLOUR SELECTION MODE direct
        short(2, 6, &i16s(&[0, 0, 200, 100])), // VDC EXTENT
        short(2, 3, &i16s(&[0])),              // LINE WIDTH SPEC MODE absolute
        short(2, 5, &i16s(&[0])),              // EDGE WIDTH SPEC MODE absolute
        short(0, 4, &[]),                      // BEGIN PICTURE BODY
        short(5, 22, &i16s(&[1])),             // INTERIOR STYLE solid
        short(5, 23, &[0, 255, 0]),            // FILL COLOUR green
        short(4, 7, &i16s(&[20, 10, 60, 10, 60, 50, 20, 50])), // POLYGON
        short(0, 5, &[]),                      // END PICTURE
        short(0, 2, &[]),                      // END METAFILE
    ])
}

fn tiny_png() -> Vec<u8> {
    let rgba = [
        255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255, 255, 255, 255, 255,
    ];
    eikopixel_png::encode_rgba8(2, 2, &rgba).expect("2x2 PNG fixture encodes")
}

fn loud_loss(error: Error, expected_code: &str) -> LossReport {
    let loss = match error {
        Error::Projection { loss } => loss,
        other => panic!("expected an Error::Projection loss, got {other:?}"),
    };
    assert!(!loss.is_faithful(), "the report must be loud");
    assert!(
        loss.entries()
            .iter()
            .any(|entry| entry.code == expected_code),
        "expected loss code {expected_code}, got {loss}"
    );
    loss
}

fn convert_ok(bytes: &[u8], from: Format, to: Format) -> Vec<u8> {
    let (output, report) =
        convert(bytes, from, to).unwrap_or_else(|error| panic!("{from} -> {to}: {error}"));
    assert!(!output.is_empty(), "{from} -> {to} produced no bytes");
    assert!(report.is_faithful(), "{from} -> {to} report: {report}");
    output
}

// ---------------------------------------------------------------------------
// The original SVG <-> EMF pairs.
// ---------------------------------------------------------------------------

#[test]
fn svg_to_emf_returns_emf_bytes_and_a_faithful_report() {
    let (emf, report) = convert(SIMPLE_SVG.as_bytes(), Format::Svg, Format::Emf)
        .expect("SVG -> EMF conversion succeeds");
    assert!(!emf.is_empty());
    // EMF envelope: record type 1 (EMR_HEADER) and the " EMF" signature at
    // byte offset 40.
    assert_eq!(&emf[..4], &[1, 0, 0, 0]);
    assert_eq!(&emf[40..44], b" EMF");
    assert_eq!(report, LossReport::faithful());
    assert!(report.is_faithful());
}

#[test]
fn emf_to_svg_round_trips_through_the_hub() {
    let (emf, report) = convert(SIMPLE_SVG.as_bytes(), Format::Svg, Format::Emf)
        .expect("SVG -> EMF conversion succeeds");
    assert!(report.is_faithful());
    let (svg, report) =
        convert(&emf, Format::Emf, Format::Svg).expect("EMF -> SVG conversion succeeds");
    assert!(report.is_faithful());
    let svg = String::from_utf8(svg).expect("SVG output is UTF-8");
    assert!(svg.starts_with("<?xml"), "{svg}");
    assert!(svg.contains("<svg"), "{svg}");
}

// ---------------------------------------------------------------------------
// The vector matrix (SVG, EMF, CGM, PDF, PS) through the Eikogram Drawing Model.
// ---------------------------------------------------------------------------

#[test]
fn cgm_fixture_converts_to_every_vector_target() {
    let cgm = cgm_fill_fixture();
    let svg =
        String::from_utf8(convert_ok(&cgm, Format::Cgm, Format::Svg)).expect("SVG output is UTF-8");
    assert!(svg.starts_with("<?xml"), "{svg}");
    assert!(svg.contains("<svg"), "{svg}");

    let emf = convert_ok(&cgm, Format::Cgm, Format::Emf);
    assert_eq!(&emf[..4], &[1, 0, 0, 0]);
    assert_eq!(&emf[40..44], b" EMF");

    let pdf = convert_ok(&cgm, Format::Cgm, Format::Pdf);
    assert!(pdf.starts_with(b"%PDF-"), "{:?}", &pdf[..pdf.len().min(8)]);
    assert!(pdf.ends_with(b"%%EOF\n"));
}

#[test]
fn cgm_clear_text_input_projects_through_the_hub() {
    for target in [Format::Svg, Format::Emf] {
        let output = convert_ok(CLEAR_TEXT_CGM.as_bytes(), Format::Cgm, target);
        if target == Format::Svg {
            let svg = String::from_utf8(output).expect("SVG output is UTF-8");
            assert!(svg.starts_with("<?xml"), "{svg}");
            assert!(svg.contains("<svg"), "{svg}");
        }
    }
    // The sample's circle cannot lower to PDF faithfully (approximated as
    // cubic Beziers): the hub answers with the loud loss report.
    let error = match convert(CLEAR_TEXT_CGM.as_bytes(), Format::Cgm, Format::Pdf) {
        Ok((output, report)) => panic!(
            "clear-text CGM -> PDF must be loud for a circle, got {} bytes, report {report}",
            output.len()
        ),
        Err(error) => error,
    };
    loud_loss(error, "shape-approximated");
}

#[test]
fn every_ordered_vector_pair_is_faithful_or_loud() {
    let cgm = cgm_fill_fixture();
    let emf = convert_ok(&cgm, Format::Cgm, Format::Emf);
    let pdf = convert_ok(&cgm, Format::Cgm, Format::Pdf);
    let svg = convert_ok(&cgm, Format::Cgm, Format::Svg);
    let ps = convert_ok(&cgm, Format::Cgm, Format::Ps);
    let samples = [
        (Format::Cgm, cgm),
        (Format::Emf, emf),
        (Format::Pdf, pdf),
        (Format::Svg, svg),
        (Format::Ps, ps),
    ];
    let sample = |format: Format| -> &[u8] {
        &samples
            .iter()
            .find(|(candidate, _)| *candidate == format)
            .expect("sample present")
            .1
    };

    // Faithful pairs: every target projection carries the drawing cleanly.
    for (from, to) in [
        (Format::Cgm, Format::Svg),
        (Format::Cgm, Format::Emf),
        (Format::Cgm, Format::Pdf),
        (Format::Cgm, Format::Ps),
        (Format::Pdf, Format::Svg),
        (Format::Pdf, Format::Emf),
        (Format::Pdf, Format::Cgm),
        (Format::Pdf, Format::Ps),
        (Format::Emf, Format::Svg),
        (Format::Emf, Format::Pdf),
        (Format::Svg, Format::Emf),
        (Format::Ps, Format::Svg),
        (Format::Ps, Format::Emf),
        (Format::Ps, Format::Cgm),
        (Format::Ps, Format::Pdf),
    ] {
        let output = convert_ok(sample(from), from, to);
        if to == Format::Cgm {
            assert!(eikogram_cgm::Document::parse(&output).is_ok());
        }
        if to == Format::Ps {
            assert!(output.starts_with(b"%!PS-Adobe-3.0"));
        }
    }

    // Loud pairs: the published projection refuses what it cannot carry and
    // names the loss.
    for (from, to, code) in [
        // The SVG ingest carries device-space fields CGM/PDF/PS cannot express.
        (Format::Svg, Format::Cgm, "cgm-lower-draw-field"),
        (Format::Svg, Format::Pdf, "run-device-paint"),
        (Format::Svg, Format::Ps, "run-device-paint"),
        // The EMF projection always carries stroke line style; CGM cannot,
        // and PostScript splits a combined fill/stroke run.
        (Format::Emf, Format::Cgm, "cgm-lower-line-style"),
        (Format::Emf, Format::Ps, "paint-split"),
    ] {
        let error = match convert(sample(from), from, to) {
            Ok((output, report)) => panic!(
                "{from} -> {to} must be loud, got {} bytes and report {report}",
                output.len()
            ),
            Err(error) => error,
        };
        loud_loss(error, code);
    }
}

// ---------------------------------------------------------------------------
// The PostScript lane (Format::Ps) through the eikogram drawing projection.
// ---------------------------------------------------------------------------

#[test]
fn postscript_fixture_converts_to_svg_and_rasterizes_to_png() {
    let svg = String::from_utf8(convert_ok(SIMPLE_PS.as_bytes(), Format::Ps, Format::Svg))
        .expect("SVG output is UTF-8");
    assert!(svg.starts_with("<?xml"), "{svg}");
    assert!(svg.contains("<svg"), "{svg}");

    let (png, report) = convert(SIMPLE_PS.as_bytes(), Format::Ps, Format::Png)
        .expect("PS -> PNG conversion succeeds");
    assert!(report.is_faithful(), "PS -> PNG report: {report}");
    assert_eq!(&png[..8], &[0x89, b'P', b'N', b'G', 0x0d, 0x0a, 0x1a, 0x0a]);
    let surface = surface_of_png(&png);
    assert_eq!((surface.width, surface.height), (100, 100));
    // The red fill covers x 10..40 and (PostScript y up) screen y 50..80.
    assert_eq!(rgba_pixel(&surface, 20, 65), [204, 0, 0, 255]);
    assert_eq!(rgba_pixel(&surface, 20, 30), [0, 0, 0, 0]);
    assert_eq!(rgba_pixel(&surface, 50, 65), [0, 0, 0, 0]);

    let dib = convert_ok(SIMPLE_PS.as_bytes(), Format::Ps, Format::Dib);
    assert_eq!(&dib[..4], &[40, 0, 0, 0]);
}

#[test]
fn a_clean_drawing_converts_to_postscript_through_drawing_to_postscript() {
    let cgm = cgm_fill_fixture();
    let (ps, report) =
        convert(&cgm, Format::Cgm, Format::Ps).expect("CGM -> PS conversion succeeds");
    assert!(report.is_faithful(), "CGM -> PS report: {report}");
    let text = std::str::from_utf8(&ps).expect("PS output is UTF-8");
    assert!(text.starts_with("%!PS-Adobe-3.0"), "{text}");
    assert!(text.contains("%%BoundingBox: 0 0 200 100"), "{text}");
    assert!(text.contains("fill"), "{text}");
    assert!(text.trim_end().ends_with("showpage"), "{text}");

    // The lowered page projects back into the same drawing.
    let (svg, report) = convert(&ps, Format::Ps, Format::Svg).expect("PS -> SVG succeeds");
    assert!(report.is_faithful(), "PS -> SVG report: {report}");
    let svg = String::from_utf8(svg).expect("SVG output is UTF-8");
    assert!(svg.contains("<svg"), "{svg}");
}

#[test]
fn svg_to_postscript_is_loud_about_svg_device_paint() {
    // The SVG ingest carries resolved device paint (and shape provenance)
    // the PostScript lowerer refuses, so the hub answers the projection loss.
    let error = convert(SIMPLE_SVG.as_bytes(), Format::Svg, Format::Ps)
        .expect_err("SVG -> PS must be loud");
    loud_loss(error, "run-device-paint");
}

#[test]
fn lossy_postscript_input_is_loud_not_silent() {
    for target in [Format::Svg, Format::Png] {
        let error = convert(LOSSY_PS.as_bytes(), Format::Ps, target)
            .expect_err("shfill cannot project faithfully");
        loud_loss(error, "operator-unsupported");
    }
    // A lex error surfaces as a lossy projection, not silent success.
    let error = convert(b")", Format::Ps, Format::Svg).expect_err("the source does not lex");
    loud_loss(error, "parse");
}

#[test]
fn qr_and_postscript_pairs_are_wired_through_the_drawing_model() {
    let (_matrix, qr_bytes) = qr_fixture();
    // QR -> PS lowers the symbols' rectangles as paths; the pair is wired
    // and faithful-or-loud rather than unsupported.
    let error = convert(&qr_bytes, Format::Qr, Format::Ps).expect_err("QR -> PS is loud");
    loud_loss(error, "shape-approximated");

    // PS -> QR reaches the matrix projection through the drawing model and
    // refuses a non-symbol drawing loudly.
    let ps = convert_ok(&cgm_fill_fixture(), Format::Cgm, Format::Ps);
    let error = convert(&ps, Format::Ps, Format::Qr).expect_err("a plain PS is not a QR matrix");
    loud_loss(error, "empty-matrix");
}

// ---------------------------------------------------------------------------
// The raster lane (PNG <-> DIB) through the eikopixel pixel surface.
// ---------------------------------------------------------------------------

#[test]
fn png_and_dib_round_trip_through_the_pixel_surface() {
    let rgba = [
        255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255, 255, 255, 255, 255,
    ];
    let png = tiny_png();
    let (dib, report) = convert(&png, Format::Png, Format::Dib).expect("PNG -> DIB succeeds");
    assert!(!dib.is_empty(), "PNG -> DIB produced no bytes");
    assert!(report.is_faithful(), "PNG -> DIB report: {report}");
    // BITMAPINFOHEADER: the leading biSize word is 40.
    assert_eq!(&dib[..4], &[40, 0, 0, 0]);

    let (png_again, report) = convert(&dib, Format::Dib, Format::Png).expect("DIB -> PNG succeeds");
    assert!(report.is_faithful(), "DIB -> PNG report: {report}");
    assert_eq!(
        &png_again[..8],
        &[0x89, b'P', b'N', b'G', 0x0d, 0x0a, 0x1a, 0x0a]
    );
    let decoded = eikopixel_png::Png::decode(&png_again).expect("output PNG decodes");
    let surface = decoded.to_surface().expect("output PNG yields a surface");
    assert_eq!(surface.width, 2);
    assert_eq!(surface.height, 2);
    assert_eq!(
        surface.rgba8_pixels().expect("RGBA-8 surface"),
        rgba.as_slice()
    );
}

// ---------------------------------------------------------------------------
// The rasterization lane (vector -> PNG/DIB) through eikogram::raster.
// ---------------------------------------------------------------------------

fn surface_of_png(bytes: &[u8]) -> eikopixel::Surface {
    let png = eikopixel_png::Png::decode(bytes).expect("PNG decodes");
    png.to_surface().expect("PNG yields a surface")
}

fn rgba_pixel(surface: &eikopixel::Surface, x: u32, y: u32) -> [u8; 4] {
    let pixels = surface.rgba8_pixels().expect("RGBA-8 surface");
    let index = y as usize * surface.stride + x as usize * 4;
    [
        pixels[index],
        pixels[index + 1],
        pixels[index + 2],
        pixels[index + 3],
    ]
}

#[test]
fn svg_rasterizes_to_png_with_the_expected_pixels() {
    let (png, report) = convert(SIMPLE_SVG.as_bytes(), Format::Svg, Format::Png)
        .expect("SVG -> PNG conversion succeeds");
    assert!(report.is_faithful(), "SVG -> PNG report: {report}");
    assert_eq!(&png[..8], &[0x89, b'P', b'N', b'G', 0x0d, 0x0a, 0x1a, 0x0a]);
    let surface = surface_of_png(&png);
    assert_eq!((surface.width, surface.height), (10, 10));
    // The red rect occupies x 1..5, y 1..5; outside is transparent.
    assert_eq!(rgba_pixel(&surface, 1, 1), [255, 0, 0, 255]);
    assert_eq!(rgba_pixel(&surface, 4, 4), [255, 0, 0, 255]);
    assert_eq!(rgba_pixel(&surface, 0, 0), [0, 0, 0, 0]);
    assert_eq!(rgba_pixel(&surface, 5, 5), [0, 0, 0, 0]);
}

#[test]
fn svg_rasterizes_to_dib() {
    let (dib, report) = convert(SIMPLE_SVG.as_bytes(), Format::Svg, Format::Dib)
        .expect("SVG -> DIB conversion succeeds");
    assert!(report.is_faithful(), "SVG -> DIB report: {report}");
    assert_eq!(&dib[..4], &[40, 0, 0, 0]);
    let image = eikopixel_dib::DibImage::parse(&dib).expect("output DIB parses");
    let surface = image.to_surface().expect("DIB yields a surface");
    assert_eq!((surface.width, surface.height), (10, 10));
    assert_eq!(rgba_pixel(&surface, 1, 1), [255, 0, 0, 255]);
}

#[test]
fn every_vector_source_rasterizes_to_png() {
    let cgm = cgm_fill_fixture();
    let emf = convert_ok(&cgm, Format::Cgm, Format::Emf);
    let pdf = convert_ok(&cgm, Format::Cgm, Format::Pdf);
    let svg = convert_ok(&cgm, Format::Cgm, Format::Svg);
    let ps = convert_ok(&cgm, Format::Cgm, Format::Ps);
    for (from, bytes) in [
        (Format::Cgm, cgm),
        (Format::Emf, emf),
        (Format::Pdf, pdf),
        (Format::Svg, svg),
        (Format::Ps, ps),
    ] {
        let (png, report) = convert(&bytes, from, Format::Png)
            .unwrap_or_else(|error| panic!("{from} -> PNG: {error}"));
        assert!(report.is_faithful(), "{from} -> PNG report: {report}");
        assert_eq!(&png[..8], &[0x89, b'P', b'N', b'G', 0x0d, 0x0a, 0x1a, 0x0a]);
        let surface = surface_of_png(&png);
        assert!(
            surface.width > 0 && surface.height > 0,
            "{from} -> PNG surface"
        );
        let pixels = surface.rgba8_pixels().expect("RGBA-8 surface");
        let chunks = pixels.as_chunks::<4>().0;
        let opaque = chunks.iter().filter(|px| px[3] > 0).count();
        assert!(opaque > 0, "{from} -> PNG must have opaque pixels");
        if from != Format::Emf {
            // The EMF projection of the fixture carries a black fill/stroke;
            // the other vector sources preserve the green fill.
            let green = chunks
                .iter()
                .filter(|px| px[1] > 0 && px[0] == 0 && px[3] > 0)
                .count();
            assert!(green > 0, "{from} -> PNG must contain the green polygon");
        }
    }
}

const TEXT_SVG: &str = concat!(
    "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"40\" height=\"20\">",
    "<rect x=\"0\" y=\"0\" width=\"5\" height=\"5\" fill=\"#000000\"/>",
    "<text x=\"2\" y=\"12\" font-size=\"10\">Hi</text>",
    "</svg>"
);

#[test]
fn rasterizing_a_drawing_with_text_is_loud() {
    for target in [Format::Png, Format::Dib] {
        let error = convert(TEXT_SVG.as_bytes(), Format::Svg, target)
            .expect_err("text cannot be rasterized faithfully");
        loud_loss(error, "text");
    }
}

// ---------------------------------------------------------------------------
// Unsupported pairs and decode failures.
// ---------------------------------------------------------------------------

#[test]
fn raster_and_unimplemented_pairs_answer_a_clear_error() {
    for (from, to) in [
        // Raster -> vector tracing has no projection yet.
        (Format::Png, Format::Svg),
        (Format::Dib, Format::Emf),
        (Format::Png, Format::Cgm),
        (Format::Dib, Format::Pdf),
        (Format::Png, Format::Ps),
        (Format::Dib, Format::Ps),
        // Same-format pairs are not conversions.
        (Format::Svg, Format::Svg),
        (Format::Ps, Format::Ps),
        (Format::Png, Format::Png),
        (Format::Qr, Format::Qr),
    ] {
        let error = convert(b"", from, to).expect_err("unsupported pair");
        assert_eq!(error, Error::Unsupported { from, to });
        let message = error.to_string();
        assert!(message.contains(from.name()), "{message}");
        assert!(message.contains(to.name()), "{message}");
    }
    let raster_message = convert(b"", Format::Png, Format::Svg)
        .expect_err("vector tracing is unsupported")
        .to_string();
    assert!(
        raster_message.contains("raster -> vector tracing"),
        "the raster/vector error explains the gap: {raster_message}"
    );
}

#[test]
fn format_names_are_stable() {
    assert_eq!(Format::Svg.name(), "svg");
    assert_eq!(Format::Emf.name(), "emf");
    assert_eq!(Format::Cgm.name(), "cgm");
    assert_eq!(Format::Pdf.name(), "pdf");
    assert_eq!(Format::Ps.name(), "ps");
    assert_eq!(Format::Png.name(), "png");
    assert_eq!(Format::Dib.name(), "dib");
    assert_eq!(Format::Qr.name(), "qr");
    assert!(Format::Cgm.is_vector());
    assert!(Format::Ps.is_vector());
    assert!(Format::Png.is_raster());
    assert!(Format::Dib.is_raster());
    assert!(Format::Qr.is_matrix());
    assert!(!Format::Qr.is_vector());
    assert!(!Format::Qr.is_raster());
    assert!(Format::Cgm.has_drawing_projection());
    assert!(Format::Ps.has_drawing_projection());
    assert!(Format::Png.has_surface_projection());
    assert!(Format::Qr.has_matrix_projection());
    assert!(!Format::Svg.has_matrix_projection());
}

#[test]
fn invalid_source_bytes_answer_a_decode_error() {
    let error = convert(b"\xff\xfe", Format::Svg, Format::Emf).expect_err("not UTF-8");
    assert!(matches!(
        error,
        Error::Decode {
            format: Format::Svg,
            ..
        }
    ));
    let error = convert(b"not an emf", Format::Emf, Format::Svg).expect_err("not EMF");
    assert!(matches!(
        error,
        Error::Decode {
            format: Format::Emf,
            ..
        }
    ));
    let error = convert(b"\x01\x02\x03", Format::Cgm, Format::Svg).expect_err("not CGM");
    assert!(matches!(
        error,
        Error::Decode {
            format: Format::Cgm,
            ..
        }
    ));
    let error = convert(b"not a pdf", Format::Pdf, Format::Svg).expect_err("not PDF");
    assert!(matches!(
        error,
        Error::Decode {
            format: Format::Pdf,
            ..
        }
    ));
    let error = convert(b"\xff\xfe", Format::Ps, Format::Svg).expect_err("not UTF-8 PS");
    assert!(matches!(
        error,
        Error::Decode {
            format: Format::Ps,
            ..
        }
    ));
    let error = convert(b"not a png", Format::Png, Format::Dib).expect_err("not PNG");
    assert!(matches!(
        error,
        Error::Decode {
            format: Format::Png,
            ..
        }
    ));
    let error = convert(b"not a dib", Format::Dib, Format::Png).expect_err("not DIB");
    assert!(matches!(
        error,
        Error::Decode {
            format: Format::Dib,
            ..
        }
    ));
    let error = convert(b"not a qr png", Format::Qr, Format::Svg).expect_err("not a QR PNG");
    assert!(matches!(
        error,
        Error::Decode {
            format: Format::Qr,
            ..
        }
    ));
}

// ---------------------------------------------------------------------------
// The QR lane (Format::Qr) through the eikomatrix matrix-symbol super-model.
// ---------------------------------------------------------------------------

fn qr_fixture() -> (QrMatrix, Vec<u8>) {
    let matrix = encode("HELLO WORLD").expect("QR fixture encodes");
    let bytes = eikomatrix_qr::to_png(&matrix, &PngOptions::default());
    (matrix, bytes)
}

fn qr_from_png(bytes: &[u8]) -> QrMatrix {
    let surface = eikopixel_png::Png::decode(bytes)
        .expect("QR PNG decodes")
        .to_surface()
        .expect("QR PNG yields a surface");
    from_surface(&surface).expect("QR PNG carries a matrix symbol")
}

#[test]
fn qr_bytes_round_trip_through_svg() {
    let (matrix, qr_bytes) = qr_fixture();
    let (svg, report) = convert(&qr_bytes, Format::Qr, Format::Svg).expect("QR -> SVG succeeds");
    assert!(report.is_faithful(), "QR -> SVG report: {report}");
    let svg = String::from_utf8(svg).expect("SVG output is UTF-8");
    assert!(svg.contains("<svg"), "{svg}");

    let (recovered, report) = convert(svg.as_bytes(), Format::Svg, Format::Qr).expect("SVG -> QR");
    assert!(report.is_faithful(), "SVG -> QR report: {report}");
    assert_eq!(
        recovered, qr_bytes,
        "SVG -> QR re-emits the canonical QR bytes"
    );
    assert_eq!(qr_from_png(&recovered), matrix);
}

#[test]
fn qr_bytes_round_trip_through_png_and_dib() {
    let (matrix, qr_bytes) = qr_fixture();

    let (png, report) = convert(&qr_bytes, Format::Qr, Format::Png).expect("QR -> PNG succeeds");
    assert!(report.is_faithful(), "QR -> PNG report: {report}");
    assert_eq!(&png[..8], &[0x89, b'P', b'N', b'G', 0x0d, 0x0a, 0x1a, 0x0a]);
    assert_eq!(qr_from_png(&png), matrix);

    let (qr_again, report) = convert(&png, Format::Png, Format::Qr).expect("PNG -> QR succeeds");
    assert!(report.is_faithful(), "PNG -> QR report: {report}");
    assert_eq!(
        qr_again, qr_bytes,
        "PNG -> QR re-emits the canonical QR bytes"
    );

    let (dib, report) = convert(&qr_bytes, Format::Qr, Format::Dib).expect("QR -> DIB succeeds");
    assert!(report.is_faithful(), "QR -> DIB report: {report}");
    assert_eq!(&dib[..4], &[40, 0, 0, 0]);
    let (qr_from_dib, report) = convert(&dib, Format::Dib, Format::Qr).expect("DIB -> QR succeeds");
    assert!(report.is_faithful(), "DIB -> QR report: {report}");
    assert_eq!(qr_from_dib, qr_bytes);
}

#[test]
fn qr_projects_to_every_vector_target_and_back() {
    let (_matrix, qr_bytes) = qr_fixture();

    for target in [Format::Svg, Format::Emf, Format::Cgm, Format::Pdf] {
        let (output, report) = convert(&qr_bytes, Format::Qr, target)
            .unwrap_or_else(|error| panic!("QR -> {target}: {error}"));
        assert!(!output.is_empty(), "QR -> {target} produced no bytes");
        assert!(report.is_faithful(), "QR -> {target} report: {report}");

        match target {
            Format::Svg => {
                let svg = std::str::from_utf8(&output).expect("SVG output is UTF-8");
                assert!(svg.contains("<svg"), "{svg}");
            }
            Format::Emf => {
                assert_eq!(&output[..4], &[1, 0, 0, 0]);
                assert_eq!(&output[40..44], b" EMF");
            }
            Format::Cgm => {
                assert!(eikogram_cgm::Document::parse(&output).is_ok());
            }
            Format::Pdf => {
                assert!(output.starts_with(b"%PDF-"));
                assert!(output.ends_with(b"%%EOF\n"));
            }
            _ => unreachable!(),
        }

        if target == Format::Emf {
            // The EMF drawing projection lowers the symbol to path bodies
            // the matrix projection does not recover as module shapes.
            let error = match convert(&output, target, Format::Qr) {
                Ok((bytes, report)) => panic!(
                    "EMF -> QR must be loud, got {} bytes and report {report}",
                    bytes.len()
                ),
                Err(error) => error,
            };
            loud_loss(error, "empty-matrix");
        } else {
            let (back, report) = convert(&output, target, Format::Qr)
                .unwrap_or_else(|error| panic!("{target} -> QR: {error}"));
            assert!(report.is_faithful(), "{target} -> QR report: {report}");
            assert_eq!(back, qr_bytes, "{target} -> QR recovers the symbol");
        }
    }
}

#[test]
fn qr_lane_refuses_non_symbol_sources_loudly() {
    // A plain SVG that is not a matrix symbol is refused loudly.
    let error = convert(SIMPLE_SVG.as_bytes(), Format::Svg, Format::Qr)
        .expect_err("a non-symbol SVG is not a QR matrix");
    assert!(matches!(error, Error::Projection { .. }), "{error:?}");

    // A plain PNG that is not a matrix symbol is refused loudly.
    let png = tiny_png();
    let error =
        convert(&png, Format::Png, Format::Qr).expect_err("a non-symbol PNG is not a QR matrix");
    assert!(matches!(error, Error::Projection { .. }), "{error:?}");
}
