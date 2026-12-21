//! The eikogram projection contract on the SVG format model: the
//! `ToDrawing` / `FromDrawing` trait impls and their `LossReport` errors.

use eikogram::{FromDrawing, ToDrawing};
use eikogram_svg::eikogram::{drawing_to_svg, SvgSource};
use eikogram_svg::{Document, Profile};

const SOURCE: &str = concat!(
    "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"10\" height=\"10\">",
    "<rect x=\"1\" y=\"1\" width=\"4\" height=\"4\" fill=\"#ff0000\"/>",
    "</svg>"
);

#[test]
fn projections_round_trip_through_the_traits() {
    let drawing = SvgSource::new(SOURCE)
        .to_drawing()
        .expect("SVG source projects into a drawing");
    let document = Document::from_drawing(&drawing).expect("drawing projects into the SVG model");
    let svg = eikogram_svg::serialize(&document, Profile::EmfsvgSvgBuilder);
    assert!(svg.contains("<rect"), "{svg}");
    assert_eq!(drawing_to_svg(&drawing), svg);
}

#[test]
fn projection_errors_are_loss_reports() {
    let loss = SvgSource::new("<svg><unclosed")
        .to_drawing()
        .expect_err("malformed SVG does not project");
    assert!(!loss.is_faithful());
    assert_eq!(loss.entries().len(), 1);
    assert_eq!(loss.entries()[0].code, "svg-ingest");
}
