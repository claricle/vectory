//! Gradient fills and opacity through the SVG <-> eikogram Drawing
//! projection: parse -> Drawing -> serialize round trips, the loss reports
//! for what cannot be represented, and the emitted gradient definitions.
//!
//! The whole file is the `gradients` feature's lane (eikogram/eikogram-svg-ruby#178).
#![cfg(feature = "gradients")]

use eikogram::FromDrawing;
use eikogram::{
    Arrangement, Canvas, Color, Draw, DrawBody, Drawing, Fill, FillStyle, Gradient, GradientKind,
    GradientPoint, GradientSpread, GradientStop, GradientUnits, Item, Matrix, PathPaint, Preamble,
    ShapeDraw, ShapeKind, ToDrawing,
};
use eikogram_svg::eikogram::{
    drawing_to_document, drawing_to_svg, drawing_to_svg_string, SvgSource,
};
use eikogram_svg::Document;

fn first_draw_paint(drawing: &Drawing) -> &PathPaint {
    drawing
        .items
        .iter()
        .find_map(|item| match item {
            Item::Draw(draw) => Some(&draw.paint),
            _ => None,
        })
        .expect("a drawn run")
}

fn gradient_of(fill: Option<&Fill>) -> &Gradient {
    match &fill.expect("fill present").style {
        FillStyle::Gradient(gradient) => gradient,
        other => panic!("expected a gradient fill, got {other:?}"),
    }
}

const LINEAR_GRADIENT_SVG: &str = r##"<svg xmlns="http://www.w3.org/2000/svg" width="10" height="10">
<defs>
<linearGradient id="g" x1="0" y1="0" x2="1" y2="0">
<stop offset="0" stop-color="#ff0000"/>
<stop offset="1" stop-color="#0000ff" stop-opacity="0.5"/>
</linearGradient>
</defs>
<rect x="1" y="1" width="4" height="4" fill="url(#g)" fill-opacity="0.8"/>
</svg>"##;

#[test]
fn linear_gradient_round_trips_through_the_drawing() {
    let drawing = SvgSource::new(LINEAR_GRADIENT_SVG)
        .to_drawing()
        .expect("gradient SVG projects");
    let paint = first_draw_paint(&drawing);
    let gradient = gradient_of(paint.fill.as_ref());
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
    assert_eq!(
        gradient.stops,
        vec![
            GradientStop::new(0.0, Color::new(255, 0, 0), 1.0),
            GradientStop::new(1.0, Color::new(0, 0, 255), 0.5),
        ]
    );
    assert_eq!(paint.fill.as_ref().expect("fill").opacity, 0.8);
    assert_eq!(paint.opacity, 1.0);

    let svg = drawing_to_svg_string(&drawing).expect("drawing serializes");
    assert!(svg.contains("<linearGradient id=\"grad-1\""), "{svg}");
    assert!(svg.contains("x1=\"0.0000\""), "{svg}");
    assert!(svg.contains("stop-color=\"#FF0000\""), "{svg}");
    assert!(svg.contains("stop-color=\"#0000FF\""), "{svg}");
    assert!(svg.contains("stop-opacity=\"0.5000\""), "{svg}");
    assert!(svg.contains("fill=\"url(#grad-1)\""), "{svg}");
    assert!(svg.contains("fill-opacity=\"0.8000\""), "{svg}");

    // Re-ingesting the emitted SVG reproduces the same paint (one semantic
    // gradient, independent of the definition id).
    let reparsed = SvgSource::new(svg.as_str())
        .to_drawing()
        .expect("emitted gradient SVG re-projects");
    assert_eq!(first_draw_paint(&reparsed), paint);
}

#[test]
fn radial_gradient_units_transform_and_href_inheritance_round_trip() {
    let source = r##"<svg xmlns="http://www.w3.org/2000/svg" width="20" height="20">
<defs>
<linearGradient id="base" x1="0" y1="0" x2="0" y2="1">
<stop offset="0%" stop-color="red"/>
<stop offset="100%" stop-color="lime" stop-opacity="0.25"/>
</linearGradient>
<radialGradient id="r" href="#base" gradientUnits="userSpaceOnUse" cx="10" cy="10" r="8"
  fx="6" fy="6" fr="1" spreadMethod="reflect"
  gradientTransform="matrix(1 0 0 1 2 3)"/>
</defs>
<rect x="1" y="1" width="18" height="18" fill="url(#r)" stroke="#00ff00"
  stroke-width="2" stroke-opacity="0.5" opacity="0.75"/>
</svg>"##;
    let drawing = SvgSource::new(source)
        .to_drawing()
        .expect("radial gradient SVG projects");
    let paint = first_draw_paint(&drawing);
    let gradient = gradient_of(paint.fill.as_ref());
    assert_eq!(gradient.units, GradientUnits::UserSpaceOnUse);
    assert_eq!(gradient.spread, GradientSpread::Reflect);
    assert_eq!(
        gradient.transform,
        Some(Matrix {
            m11: 1.0,
            m12: 0.0,
            m21: 0.0,
            m22: 1.0,
            dx: 2.0,
            dy: 3.0,
        })
    );
    assert_eq!(
        gradient.kind,
        GradientKind::Radial {
            center: GradientPoint::new(10.0, 10.0),
            radius: 8.0,
            focal: Some(GradientPoint::new(6.0, 6.0)),
            focal_radius: Some(1.0),
        }
    );
    // The href base supplied the stops (with the percentage offsets).
    assert_eq!(gradient.stops.len(), 2);
    assert_eq!(gradient.stops[0].color, Color::new(255, 0, 0));
    assert_eq!(gradient.stops[1].color, Color::new(0, 255, 0));
    assert_eq!(gradient.stops[1].alpha, 0.25);
    assert_eq!(paint.opacity, 0.75);
    match paint.stroke.as_ref().expect("stroke") {
        eikogram::Stroke::Solid { color, opacity, .. } => {
            assert_eq!(*color, Color::new(0, 255, 0));
            assert_eq!(*opacity, 0.5);
        }
        other => panic!("expected a solid stroke, got {other:?}"),
    }

    let svg = drawing_to_svg_string(&drawing).expect("drawing serializes");
    assert!(svg.contains("<radialGradient id=\"grad-1\""), "{svg}");
    assert!(svg.contains("gradientUnits=\"userSpaceOnUse\""), "{svg}");
    assert!(svg.contains("spreadMethod=\"reflect\""), "{svg}");
    assert!(svg.contains("fx=\"6.0000\""), "{svg}");
    assert!(svg.contains("fr=\"1.0000\""), "{svg}");
    assert!(
        svg.contains("gradientTransform=\"matrix(1.0000 0.0000 0.0000 1.0000 2.0000 3.0000)\""),
        "{svg}"
    );
    assert!(svg.contains("stroke-opacity=\"0.5000\""), "{svg}");
    assert!(svg.contains("opacity=\"0.7500\""), "{svg}");

    let reparsed = SvgSource::new(svg.as_str())
        .to_drawing()
        .expect("emitted radial gradient SVG re-projects");
    assert_eq!(first_draw_paint(&reparsed), paint);
}

#[test]
fn opaque_paint_round_trips_without_opacity_attributes() {
    let source = r##"<svg xmlns="http://www.w3.org/2000/svg" width="10" height="10">
<rect x="1" y="1" width="4" height="4" fill="#ff0000"/>
</svg>"##;
    let drawing = SvgSource::new(source).to_drawing().expect("projects");
    let svg = drawing_to_svg_string(&drawing).expect("serializes");
    assert!(!svg.contains("opacity"), "{svg}");
    assert!(!svg.contains("Gradient"), "{svg}");
}

#[test]
fn gradient_stroke_is_a_loud_loss() {
    let source = r##"<svg xmlns="http://www.w3.org/2000/svg" width="10" height="10">
<defs><linearGradient id="g"><stop offset="0" stop-color="red"/></linearGradient></defs>
<rect x="1" y="1" width="4" height="4" stroke="url(#g)"/>
</svg>"##;
    let loss = SvgSource::new(source)
        .to_drawing()
        .expect_err("gradient strokes are not representable");
    assert_eq!(loss.entries()[0].code, "svg-ingest");
    assert!(!loss.is_faithful());
}

#[test]
fn unknown_gradient_reference_is_a_loud_loss() {
    let source = r##"<svg xmlns="http://www.w3.org/2000/svg" width="10" height="10">
<rect x="1" y="1" width="4" height="4" fill="url(#missing)"/>
</svg>"##;
    let loss = SvgSource::new(source)
        .to_drawing()
        .expect_err("an unknown gradient reference is loud");
    assert_eq!(loss.entries()[0].code, "svg-ingest");
    assert!(loss.to_string().contains("missing"), "{loss}");
}

#[test]
fn unrepresentable_gradient_definitions_are_loud() {
    for definition in [
        r##"<linearGradient id="g" gradientUnits="weird"><stop offset="0" stop-color="red"/></linearGradient>"##,
        r##"<linearGradient id="g" spreadMethod="bounce"><stop offset="0" stop-color="red"/></linearGradient>"##,
        r##"<linearGradient id="g"><stop offset="0" stop-color="notacolour"/></linearGradient>"##,
        r##"<linearGradient id="g" x1="bogus"><stop offset="0" stop-color="red"/></linearGradient>"##,
        r##"<linearGradient id="g" href="#g"><stop offset="0" stop-color="red"/></linearGradient>"##,
        r##"<linearGradient id="g" href="#nowhere"/>"##,
    ] {
        let source = format!(
            r##"<svg xmlns="http://www.w3.org/2000/svg" width="10" height="10"><defs>{definition}</defs><rect width="4" height="4" fill="url(#g)"/></svg>"##
        );
        let loss = SvgSource::new(source)
            .to_drawing()
            .expect_err("unrepresentable gradient is loud");
        assert_eq!(loss.entries()[0].code, "svg-ingest", "{definition}");
    }
}

#[test]
fn drawing_gradient_emits_a_deduplicated_defs_block() {
    let gradient = Gradient::linear(
        GradientPoint::new(0.0, 0.0),
        GradientPoint::new(1.0, 0.0),
        vec![
            GradientStop::opaque(0.0, Color::new(0xFF, 0x00, 0x00)),
            GradientStop::new(1.0, Color::new(0x00, 0x00, 0xFF), 0.5),
        ],
    );
    let mut drawing = Drawing::new(Canvas {
        width: 10.0,
        height: 10.0,
        preamble: Preamble { tx: 0.0, ty: 0.0 },
        degenerate_y_repair: false,
        alias_namespace: false,
        scale: 1,
    });
    for x in [0.0, 5.0] {
        drawing.items.push(Item::Draw(Draw {
            body: DrawBody::Shape(ShapeDraw {
                kind: ShapeKind::Rect {
                    x,
                    y: 0.0,
                    width: 4.0,
                    height: 4.0,
                },
            }),
            paint: PathPaint {
                fill: Some(Fill::gradient(gradient.clone()).with_opacity(0.75)),
                stroke: None,
                clip: None,
                stroke_from_fill: false,
                opacity: 1.0,
            },
            arrangement: Arrangement::RegionFillFirst,
            ..Default::default()
        }));
    }
    let svg = drawing_to_svg(&drawing);
    assert_eq!(svg.matches("<linearGradient").count(), 1, "{svg}");
    assert_eq!(svg.matches("fill=\"url(#grad-1)\"").count(), 2, "{svg}");
    assert_eq!(svg.matches("fill-opacity=\"0.7500\"").count(), 2, "{svg}");
    // The document tree is well-formed through the SVG model.
    let document = drawing_to_document(&drawing);
    assert!(document.root.is_some());
    assert!(Document::from_drawing(&drawing).is_ok());
}
