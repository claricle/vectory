//! The hub's conversion entry point: the implemented vector pair
//! (SVG <-> EMF) through the Eikogram Drawing Model, plus the clear
//! unsupported-pair error for the raster lane.

use claricle::{convert, Error, Format, LossReport};

const SIMPLE_SVG: &str = concat!(
    "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"10\" height=\"10\">",
    "<rect x=\"1\" y=\"1\" width=\"4\" height=\"4\" fill=\"#ff0000\"/>",
    "</svg>"
);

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

#[test]
fn raster_and_unimplemented_pairs_answer_a_clear_error() {
    for (from, to) in [
        (Format::Svg, Format::Png),
        (Format::Png, Format::Svg),
        (Format::Emf, Format::Dib),
        (Format::Dib, Format::Emf),
    ] {
        let error = convert(b"", from, to).expect_err("unsupported pair");
        assert_eq!(error, Error::Unsupported { from, to });
        let message = error.to_string();
        assert!(message.contains(from.name()), "{message}");
        assert!(message.contains(to.name()), "{message}");
    }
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
}
