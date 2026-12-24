//! End-to-end SVG rasterization test: SVG source -> eikogram::Drawing ->
//! eikogram::raster::rasterize -> eikopixel::Surface.

use eikogram::raster::{rasterize, RasterOptions};
use eikogram::ToDrawing;
use eikogram_svg::eikogram::SvgSource;
use eikopixel::Surface;

fn pixel(surface: &Surface, x: u32, y: u32) -> [u8; 4] {
    let pixels = surface.rgba8_pixels().expect("RGBA-8 surface");
    let index = y as usize * surface.stride + x as usize * 4;
    [
        pixels[index],
        pixels[index + 1],
        pixels[index + 2],
        pixels[index + 3],
    ]
}

const SOURCE: &str = concat!(
    "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"10\" height=\"10\">",
    "<rect x=\"1\" y=\"1\" width=\"4\" height=\"4\" fill=\"#ff0000\"/>",
    "<circle cx=\"7\" cy=\"7\" r=\"2\" fill=\"#0000ff\"/>",
    "<line x1=\"1\" y1=\"9\" x2=\"9\" y2=\"9\" stroke=\"#00ff00\" stroke-width=\"2\"/>",
    "</svg>"
);

#[test]
fn svg_source_rasterizes_to_known_pixels() {
    let drawing = SvgSource::new(SOURCE)
        .to_drawing()
        .expect("SVG source projects into a drawing");
    let surface = rasterize(&drawing, &RasterOptions::new(1.0)).expect("faithful raster");
    assert_eq!((surface.width, surface.height), (10, 10));
    assert_eq!(pixel(&surface, 2, 2), [255, 0, 0, 255]);
    assert_eq!(pixel(&surface, 4, 4), [255, 0, 0, 255]);
    assert_eq!(pixel(&surface, 7, 7), [0, 0, 255, 255]);
    assert_eq!(pixel(&surface, 5, 9), [0, 255, 0, 255]);
    assert_eq!(pixel(&surface, 0, 0), [0, 0, 0, 0]);
    assert_eq!(pixel(&surface, 4, 7), [0, 0, 0, 0]);
}

#[test]
fn svg_decimal_coordinates_use_the_fixed_scale() {
    let source = concat!(
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"10\" height=\"10\">",
        "<rect x=\"1.5\" y=\"1\" width=\"3\" height=\"1\" fill=\"#ff0000\"/>",
        "</svg>"
    );
    let drawing = SvgSource::new(source)
        .to_drawing()
        .expect("SVG source projects into a drawing");
    assert_eq!(drawing.canvas.scale, 10_000);
    let surface = rasterize(&drawing, &RasterOptions::new(1.0)).expect("faithful raster");
    // [1.5, 4.5) x [1, 2): pixel x=2 is fully covered, x=1 and x=4 are half.
    assert_eq!(pixel(&surface, 2, 1), [255, 0, 0, 255]);
    assert_eq!(pixel(&surface, 3, 1), [255, 0, 0, 255]);
    let left = pixel(&surface, 1, 1);
    assert_eq!(left[0], 255);
    assert!(left[3] > 0 && left[3] < 255, "half-covered edge: {left:?}");
    let right = pixel(&surface, 4, 1);
    assert_eq!(right[0], 255);
    assert!(
        right[3] > 0 && right[3] < 255,
        "half-covered edge: {right:?}"
    );
    assert_eq!(pixel(&surface, 0, 1), [0, 0, 0, 0]);
    assert_eq!(pixel(&surface, 5, 1), [0, 0, 0, 0]);
}

#[test]
fn svg_group_transform_translates_content() {
    let source = concat!(
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"10\" height=\"10\">",
        "<g transform=\"translate(1,0)\">",
        "<g transform=\"translate(2,3)\">",
        "<rect x=\"0\" y=\"0\" width=\"2\" height=\"2\" fill=\"#00ff00\"/>",
        "</g></g></svg>"
    );
    let drawing = SvgSource::new(source)
        .to_drawing()
        .expect("SVG source projects into a drawing");
    let surface = rasterize(&drawing, &RasterOptions::new(1.0)).expect("faithful raster");
    // The outer group is the preamble anchor (tx = 1); the inner group adds
    // (2, 3): the rect spans [3, 5) x [3, 5).
    assert_eq!(pixel(&surface, 3, 3), [0, 255, 0, 255]);
    assert_eq!(pixel(&surface, 4, 4), [0, 255, 0, 255]);
    assert_eq!(pixel(&surface, 0, 0), [0, 0, 0, 0]);
    assert_eq!(pixel(&surface, 2, 3), [0, 0, 0, 0]);
}

#[test]
fn svg_clip_path_clips_through_the_clip_bracket() {
    let source = concat!(
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"10\" height=\"10\">",
        "<defs><clipPath id=\"c\"><rect x=\"2\" y=\"2\" width=\"4\" height=\"4\"/></clipPath></defs>",
        "<rect x=\"0\" y=\"0\" width=\"10\" height=\"10\" fill=\"#ff0000\" clip-path=\"url(#c)\"/>",
        "</svg>"
    );
    let drawing = SvgSource::new(source)
        .to_drawing()
        .expect("SVG source projects into a drawing");
    let surface = rasterize(&drawing, &RasterOptions::new(1.0)).expect("faithful raster");
    assert_eq!(pixel(&surface, 3, 3), [255, 0, 0, 255]);
    assert_eq!(pixel(&surface, 1, 3), [0, 0, 0, 0]);
    assert_eq!(pixel(&surface, 6, 3), [0, 0, 0, 0]);
}

#[test]
fn svg_text_is_reported_as_a_loss() {
    let source = concat!(
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"10\" height=\"10\">",
        "<text x=\"1\" y=\"5\" font-size=\"4\">Hi</text>",
        "</svg>"
    );
    let drawing = SvgSource::new(source)
        .to_drawing()
        .expect("SVG source projects into a drawing");
    let report = rasterize(&drawing, &RasterOptions::new(1.0)).expect_err("text is a loss");
    assert_eq!(report.entries()[0].code, "text");
}

#[cfg(feature = "gradients")]
#[test]
fn svg_fill_opacity_rasterizes_translucently() {
    let source = concat!(
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"10\" height=\"10\">",
        "<rect x=\"0\" y=\"0\" width=\"10\" height=\"10\" fill=\"#ff0000\" fill-opacity=\"0.5\"/>",
        "</svg>"
    );
    let drawing = SvgSource::new(source).to_drawing().expect("projects");
    let surface = rasterize(&drawing, &RasterOptions::new(1.0)).expect("faithful raster");
    let [r, g, b, a] = pixel(&surface, 5, 5);
    assert_eq!((r, g, b), (255, 0, 0));
    assert!((a as i32 - 128).abs() <= 2, "half-opaque fill: {a}");
}

#[cfg(feature = "gradients")]
#[test]
fn svg_gradient_fill_is_reported_as_a_loss() {
    let source = concat!(
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"10\" height=\"10\">",
        "<defs><linearGradient id=\"g\"><stop offset=\"0\" stop-color=\"#ff0000\"/>",
        "<stop offset=\"1\" stop-color=\"#0000ff\"/></linearGradient></defs>",
        "<rect x=\"0\" y=\"0\" width=\"10\" height=\"10\" fill=\"url(#g)\"/>",
        "</svg>"
    );
    let drawing = SvgSource::new(source).to_drawing().expect("projects");
    let report = rasterize(&drawing, &RasterOptions::new(1.0)).expect_err("gradients are loud");
    assert_eq!(report.entries()[0].code, "gradient-fill");
}
