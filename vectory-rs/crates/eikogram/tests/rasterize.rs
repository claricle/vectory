//! Model-level rasterization tests: fills, strokes, transforms, clips,
//! scale, alpha/background, and the loss report.
#![cfg(feature = "raster")]

use eikogram::raster::{rasterize, RasterOptions};
use eikogram::{
    ArcForm, ArcKind, BareRect, Canvas, ClipDef, ClipShape, Color, CoordJoin, DevicePoint,
    DeviceRect, Draw, DrawBody, Drawing, Fill, FillStyle, ImageArrangement, ImageDraw, Item,
    LineCap, LineJoin, Matrix, PathDraw, PathGeometry, PathPaint, PathProgram, Preamble, Raster,
    RasterFormat, Segment, ShapeDraw, ShapeKind, Stroke, Width,
};
use eikopixel::Surface;

const RED: Color = Color::new(255, 0, 0);
const GREEN: Color = Color::new(0, 255, 0);
const BLUE: Color = Color::new(0, 0, 255);

fn canvas(width: f64, height: f64) -> Canvas {
    Canvas {
        width,
        height,
        preamble: Preamble { tx: 0.0, ty: 0.0 },
        degenerate_y_repair: false,
        alias_namespace: false,
        scale: 1,
    }
}

fn paint(fill: Option<Fill>, stroke: Option<Stroke>) -> PathPaint {
    PathPaint {
        fill,
        stroke,
        clip: None,
        stroke_from_fill: false,
        #[cfg(feature = "gradients")]
        opacity: 1.0,
    }
}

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

fn rect_draw(x: f64, y: f64, width: f64, height: f64, paint: PathPaint) -> Draw {
    Draw {
        paint,
        body: DrawBody::Shape(ShapeDraw {
            kind: ShapeKind::Rect {
                x,
                y,
                width,
                height,
            },
        }),
        ..Draw::default()
    }
}

#[test]
fn rect_fill_lands_on_the_expected_pixels() {
    let mut drawing = Drawing::new(canvas(10.0, 10.0));
    drawing.items.push(Item::Draw(rect_draw(
        2.0,
        3.0,
        4.0,
        2.0,
        paint(Some(Fill::solid(RED)), None),
    )));
    let surface = rasterize(&drawing, &RasterOptions::new(1.0)).expect("faithful raster");
    assert_eq!((surface.width, surface.height), (10, 10));
    assert_eq!(surface.stride, 40);
    assert_eq!(pixel(&surface, 2, 3), [255, 0, 0, 255]);
    assert_eq!(pixel(&surface, 5, 4), [255, 0, 0, 255]);
    assert_eq!(pixel(&surface, 1, 3), [0, 0, 0, 0]);
    assert_eq!(pixel(&surface, 6, 4), [0, 0, 0, 0]);
    assert_eq!(pixel(&surface, 2, 2), [0, 0, 0, 0]);
    assert_eq!(pixel(&surface, 2, 5), [0, 0, 0, 0]);
}

#[test]
fn path_fill_closes_open_contours() {
    let mut geometry = PathGeometry::new(CoordJoin::Tuple);
    geometry.push(Segment::MoveTo { x: 2.0, y: 2.0 });
    geometry.push(Segment::LineTo { x: 8.0, y: 2.0 });
    geometry.push(Segment::LineTo { x: 5.0, y: 8.0 });
    let mut drawing = Drawing::new(canvas(10.0, 10.0));
    drawing.items.push(Item::Draw(Draw {
        paint: paint(Some(Fill::solid(BLUE)), None),
        body: DrawBody::Path(PathDraw {
            geometry,
            program: None,
        }),
        ..Draw::default()
    }));
    let surface = rasterize(&drawing, &RasterOptions::new(1.0)).expect("faithful raster");
    assert_eq!(pixel(&surface, 5, 3), [0, 0, 255, 255]);
    assert_eq!(pixel(&surface, 5, 5), [0, 0, 255, 255]);
    assert_eq!(pixel(&surface, 2, 7), [0, 0, 0, 0]);
    assert_eq!(pixel(&surface, 8, 7), [0, 0, 0, 0]);
}

#[test]
fn ellipse_renders_a_disc() {
    let mut drawing = Drawing::new(canvas(10.0, 10.0));
    drawing.items.push(Item::Draw(Draw {
        paint: paint(Some(Fill::solid(GREEN)), None),
        body: DrawBody::Shape(ShapeDraw {
            kind: ShapeKind::Ellipse {
                cx: 5.0,
                cy: 5.0,
                rx: 4.0,
                ry: 4.0,
            },
        }),
        ..Draw::default()
    }));
    let surface = rasterize(&drawing, &RasterOptions::new(1.0)).expect("faithful raster");
    assert_eq!(pixel(&surface, 5, 5), [0, 255, 0, 255]);
    assert_eq!(pixel(&surface, 0, 0), [0, 0, 0, 0]);
    assert_eq!(pixel(&surface, 9, 9), [0, 0, 0, 0]);
}

#[test]
fn stroke_width_cap_and_join_render() {
    let mut geometry = PathGeometry::new(CoordJoin::Tuple);
    geometry.push(Segment::MoveTo { x: 2.0, y: 5.0 });
    geometry.push(Segment::LineTo { x: 8.0, y: 5.0 });
    let stroke = |cap: LineCap| Stroke::Solid {
        color: GREEN,
        width: Width::Scaled(2.0),
        dash: None,
        cap: Some(cap),
        join: Some(LineJoin::Miter { limit: 4.0 }),
        #[cfg(feature = "gradients")]
        opacity: 1.0,
    };

    let mut butt = Drawing::new(canvas(10.0, 10.0));
    butt.items.push(Item::Draw(Draw {
        paint: paint(None, Some(stroke(LineCap::Butt))),
        body: DrawBody::Path(PathDraw {
            geometry: geometry.clone(),
            program: None,
        }),
        ..Draw::default()
    }));
    let surface = rasterize(&butt, &RasterOptions::new(1.0)).expect("faithful raster");
    assert_eq!(pixel(&surface, 5, 4), [0, 255, 0, 255]);
    assert_eq!(pixel(&surface, 5, 5), [0, 255, 0, 255]);
    assert_eq!(pixel(&surface, 5, 3), [0, 0, 0, 0]);
    assert_eq!(pixel(&surface, 5, 6), [0, 0, 0, 0]);
    assert_eq!(pixel(&surface, 1, 5), [0, 0, 0, 0]);

    let mut round = Drawing::new(canvas(10.0, 10.0));
    round.items.push(Item::Draw(Draw {
        paint: paint(None, Some(stroke(LineCap::Round))),
        body: DrawBody::Path(PathDraw {
            geometry,
            program: None,
        }),
        ..Draw::default()
    }));
    let surface = rasterize(&round, &RasterOptions::new(1.0)).expect("faithful raster");
    // The round cap extends one unit past the endpoint (2, 5): (1, 5) is covered.
    let cap = pixel(&surface, 1, 5);
    assert_eq!(cap[1], 255);
    assert!(cap[3] > 200, "round cap coverage: {cap:?}");
    // ... and not further left than the cap radius.
    assert_eq!(pixel(&surface, 0, 5), [0, 0, 0, 0]);
}

#[test]
fn transform_groups_and_state_pops_restore_the_ctm() {
    let mut drawing = Drawing::new(canvas(10.0, 10.0));
    drawing.items.push(Item::GroupOpen {
        transform: Matrix {
            m11: 1.0,
            m12: 0.0,
            m21: 0.0,
            m22: 1.0,
            dx: 3.0,
            dy: 1.0,
        },
    });
    drawing.items.push(Item::Draw(rect_draw(
        0.0,
        0.0,
        2.0,
        2.0,
        paint(Some(Fill::solid(RED)), None),
    )));
    drawing.items.push(Item::GroupClose);
    drawing.items.push(Item::Draw(rect_draw(
        0.0,
        0.0,
        1.0,
        1.0,
        paint(Some(Fill::solid(BLUE)), None),
    )));

    let surface = rasterize(&drawing, &RasterOptions::new(1.0)).expect("faithful raster");
    assert_eq!(pixel(&surface, 3, 1), [255, 0, 0, 255]);
    assert_eq!(pixel(&surface, 4, 2), [255, 0, 0, 255]);
    assert_eq!(pixel(&surface, 0, 1), [0, 0, 0, 0]);
    // The second rect is drawn after GroupClose, back at the origin.
    assert_eq!(pixel(&surface, 0, 0), [0, 0, 255, 255]);
    assert_eq!(pixel(&surface, 3, 0), [0, 0, 0, 0]);
}

#[test]
fn scale_matrix_and_preamble_apply() {
    let mut drawing = Drawing::new(canvas(10.0, 10.0));
    drawing.canvas.preamble = Preamble { tx: 1.0, ty: 1.0 };
    drawing.items.push(Item::GroupOpen {
        transform: Matrix {
            m11: 2.0,
            m12: 0.0,
            m21: 0.0,
            m22: 2.0,
            dx: 0.0,
            dy: 0.0,
        },
    });
    drawing.items.push(Item::Draw(rect_draw(
        0.0,
        0.0,
        1.0,
        1.0,
        paint(Some(Fill::solid(RED)), None),
    )));
    drawing.items.push(Item::GroupClose);
    let surface = rasterize(&drawing, &RasterOptions::new(1.0)).expect("faithful raster");
    // preamble (1, 1) then scale 2 => [1, 3) x [1, 3).
    assert_eq!(pixel(&surface, 1, 1), [255, 0, 0, 255]);
    assert_eq!(pixel(&surface, 2, 2), [255, 0, 0, 255]);
    assert_eq!(pixel(&surface, 0, 0), [0, 0, 0, 0]);
    assert_eq!(pixel(&surface, 3, 3), [0, 0, 0, 0]);
}

#[test]
fn raster_scale_sizes_the_surface() {
    let mut drawing = Drawing::new(canvas(10.0, 10.0));
    drawing.items.push(Item::Draw(rect_draw(
        1.0,
        1.0,
        2.0,
        2.0,
        paint(Some(Fill::solid(RED)), None),
    )));
    let surface = rasterize(&drawing, &RasterOptions::new(2.0)).expect("faithful raster");
    assert_eq!((surface.width, surface.height), (20, 20));
    assert_eq!(pixel(&surface, 2, 2), [255, 0, 0, 255]);
    assert_eq!(pixel(&surface, 5, 5), [255, 0, 0, 255]);
    assert_eq!(pixel(&surface, 1, 1), [0, 0, 0, 0]);
    assert_eq!(pixel(&surface, 6, 6), [0, 0, 0, 0]);
}

#[test]
fn background_and_alpha() {
    let drawing = Drawing::new(canvas(4.0, 4.0));

    let transparent = rasterize(&drawing, &RasterOptions::new(1.0)).expect("faithful raster");
    assert_eq!(pixel(&transparent, 0, 0), [0, 0, 0, 0]);

    let opaque = rasterize(
        &drawing,
        &RasterOptions::new(1.0).with_background([10, 20, 30, 255]),
    )
    .expect("faithful raster");
    assert_eq!(pixel(&opaque, 3, 3), [10, 20, 30, 255]);

    // A straight-alpha background keeps its alpha on untouched pixels.
    let translucent = rasterize(
        &drawing,
        &RasterOptions::new(1.0).with_background([0, 0, 255, 128]),
    )
    .expect("faithful raster");
    assert_eq!(pixel(&translucent, 0, 0), [0, 0, 255, 128]);

    // A painted shape over a translucent background stays opaque.
    let mut overlay = Drawing::new(canvas(4.0, 4.0));
    overlay.items.push(Item::Draw(rect_draw(
        0.0,
        0.0,
        2.0,
        2.0,
        paint(Some(Fill::solid(RED)), None),
    )));
    let composite = rasterize(
        &overlay,
        &RasterOptions::new(1.0).with_background([0, 0, 255, 128]),
    )
    .expect("faithful raster");
    assert_eq!(pixel(&composite, 0, 0), [255, 0, 0, 255]);
    assert_eq!(pixel(&composite, 3, 3), [0, 0, 255, 128]);
}

#[test]
fn clip_bracket_clips_the_run() {
    let mut drawing = Drawing::new(canvas(10.0, 10.0));
    drawing.items.push(Item::Draw(Draw {
        clip_bracket: Some(DeviceRect {
            left: 2,
            top: 2,
            right: 6,
            bottom: 6,
        }),
        ..rect_draw(0.0, 0.0, 10.0, 10.0, paint(Some(Fill::solid(RED)), None))
    }));
    let surface = rasterize(&drawing, &RasterOptions::new(1.0)).expect("faithful raster");
    assert_eq!(pixel(&surface, 3, 3), [255, 0, 0, 255]);
    assert_eq!(pixel(&surface, 5, 5), [255, 0, 0, 255]);
    assert_eq!(pixel(&surface, 1, 3), [0, 0, 0, 0]);
    assert_eq!(pixel(&surface, 6, 3), [0, 0, 0, 0]);
}

#[test]
fn clip_rectangle_is_restored_by_state_pop() {
    let mut drawing = Drawing::new(canvas(10.0, 10.0));
    drawing.items.push(Item::StatePush);
    drawing.items.push(Item::ClipRectangle(DeviceRect {
        left: 2,
        top: 2,
        right: 6,
        bottom: 6,
    }));
    drawing.items.push(Item::Draw(rect_draw(
        0.0,
        0.0,
        10.0,
        10.0,
        paint(Some(Fill::solid(RED)), None),
    )));
    drawing.items.push(Item::StatePop);
    drawing.items.push(Item::Draw(rect_draw(
        0.0,
        0.0,
        1.0,
        1.0,
        paint(Some(Fill::solid(BLUE)), None),
    )));
    let surface = rasterize(&drawing, &RasterOptions::new(1.0)).expect("faithful raster");
    assert_eq!(pixel(&surface, 3, 3), [255, 0, 0, 255]);
    assert_eq!(pixel(&surface, 8, 8), [0, 0, 0, 0]);
    assert_eq!(pixel(&surface, 0, 0), [0, 0, 255, 255]);
}

#[test]
fn defined_clip_reference_clips_the_paint() {
    let mut clip_geometry = PathGeometry::new(CoordJoin::Tuple);
    clip_geometry.push(Segment::MoveTo { x: 2.0, y: 2.0 });
    clip_geometry.push(Segment::LineTo { x: 6.0, y: 2.0 });
    clip_geometry.push(Segment::LineTo { x: 6.0, y: 6.0 });
    clip_geometry.push(Segment::LineTo { x: 2.0, y: 6.0 });
    clip_geometry.push(Segment::Close);
    let mut drawing = Drawing::new(canvas(10.0, 10.0));
    drawing.items.push(Item::DefineClip(ClipDef {
        id: 7,
        shape: ClipShape::Bounds(clip_geometry),
    }));
    drawing.items.push(Item::Draw(Draw {
        paint: PathPaint {
            fill: Some(Fill::solid(RED)),
            stroke: None,
            clip: Some(7),
            stroke_from_fill: false,
            #[cfg(feature = "gradients")]
            opacity: 1.0,
        },
        ..rect_draw(0.0, 0.0, 10.0, 10.0, PathPaint::default())
    }));
    let surface = rasterize(&drawing, &RasterOptions::new(1.0)).expect("faithful raster");
    assert_eq!(pixel(&surface, 3, 3), [255, 0, 0, 255]);
    assert_eq!(pixel(&surface, 1, 3), [0, 0, 0, 0]);
    assert_eq!(pixel(&surface, 6, 3), [0, 0, 0, 0]);
}

#[test]
fn canvas_device_scale_is_honoured() {
    // A drawing whose coordinates are in fixed-point device units
    // (canvas.scale = 10000), as the SVG ingest produces for decimals.
    let mut drawing = Drawing::new(Canvas {
        width: 10.0,
        height: 10.0,
        preamble: Preamble { tx: 0.0, ty: 0.0 },
        degenerate_y_repair: false,
        alias_namespace: false,
        scale: 10_000,
    });
    drawing.items.push(Item::Draw(rect_draw(
        20_000.0,
        10_000.0,
        40_000.0,
        20_000.0,
        paint(Some(Fill::solid(RED)), None),
    )));
    let surface = rasterize(&drawing, &RasterOptions::new(1.0)).expect("faithful raster");
    assert_eq!(pixel(&surface, 2, 1), [255, 0, 0, 255]);
    assert_eq!(pixel(&surface, 5, 2), [255, 0, 0, 255]);
    assert_eq!(pixel(&surface, 6, 2), [0, 0, 0, 0]);
    assert_eq!(pixel(&surface, 1, 1), [0, 0, 0, 0]);
}

#[test]
fn rounded_rect_rounds_the_corners() {
    let mut drawing = Drawing::new(canvas(10.0, 10.0));
    drawing.items.push(Item::Draw(Draw {
        paint: paint(Some(Fill::solid(RED)), None),
        body: DrawBody::Shape(ShapeDraw {
            kind: ShapeKind::RoundedRect {
                x: 1.0,
                y: 1.0,
                width: 8.0,
                height: 8.0,
                rx: 4.0,
                ry: 4.0,
            },
        }),
        ..Draw::default()
    }));
    let surface = rasterize(&drawing, &RasterOptions::new(1.0)).expect("faithful raster");
    // Radius 4 on an 8x8 square is a disc centred at (5, 5).
    assert_eq!(pixel(&surface, 5, 5), [255, 0, 0, 255]);
    assert_eq!(pixel(&surface, 4, 2), [255, 0, 0, 255]);
    // The square corner outside the rounded arc stays untouched.
    assert_eq!(pixel(&surface, 1, 1), [0, 0, 0, 0]);
}

#[test]
fn arc_segment_fills_a_quarter_disc() {
    let mut geometry = PathGeometry::new(CoordJoin::Tuple);
    geometry.push(Segment::MoveTo { x: 5.0, y: 5.0 });
    geometry.push(Segment::LineTo { x: 5.0, y: 2.0 });
    geometry.push(Segment::ArcTo {
        rx: 3.0,
        ry: 3.0,
        rotation: 0.0,
        large: false,
        sweep: true,
        x: 8.0,
        y: 5.0,
    });
    geometry.push(Segment::Close);
    let mut drawing = Drawing::new(canvas(10.0, 10.0));
    drawing.items.push(Item::Draw(Draw {
        paint: paint(Some(Fill::solid(BLUE)), None),
        body: DrawBody::Path(PathDraw {
            geometry,
            program: None,
        }),
        ..Draw::default()
    }));
    let surface = rasterize(&drawing, &RasterOptions::new(1.0)).expect("faithful raster");
    assert_eq!(pixel(&surface, 6, 3), [0, 0, 255, 255]);
    assert_eq!(pixel(&surface, 6, 4), [0, 0, 255, 255]);
    assert_eq!(pixel(&surface, 7, 2), [0, 0, 0, 0]);
    assert_eq!(pixel(&surface, 4, 4), [0, 0, 0, 0]);
}

#[test]
fn native_circular_pie_form_renders() {
    let mut drawing = Drawing::new(canvas(10.0, 10.0));
    drawing.items.push(Item::Draw(Draw {
        paint: paint(Some(Fill::solid(GREEN)), None),
        body: DrawBody::Path(PathDraw {
            geometry: PathGeometry::new(CoordJoin::Tuple),
            program: Some(PathProgram::Circular(ArcForm {
                kind: ArcKind::Pie,
                clockwise: true,
                prefix: DevicePoint { x: 0, y: 0 },
                finish: DevicePoint { x: 8, y: 5 },
                arc_box: DeviceRect {
                    left: 2,
                    top: 2,
                    right: 8,
                    bottom: 8,
                },
                start: DevicePoint { x: 8, y: 5 },
                end: DevicePoint { x: 5, y: 8 },
            })),
        }),
        ..Draw::default()
    }));
    let surface = rasterize(&drawing, &RasterOptions::new(1.0)).expect("faithful raster");
    // The quarter sector spans the bottom-right quadrant from the centre.
    assert_eq!(pixel(&surface, 6, 6), [0, 255, 0, 255]);
    assert_eq!(pixel(&surface, 4, 4), [0, 0, 0, 0]);
    assert_eq!(pixel(&surface, 6, 4), [0, 0, 0, 0]);
    assert_eq!(pixel(&surface, 4, 6), [0, 0, 0, 0]);
}

#[test]
fn bare_rect_provenance_parses_and_fills() {
    let mut drawing = Drawing::new(canvas(10.0, 10.0));
    drawing.items.push(Item::Draw(Draw {
        body: DrawBody::BareRect(BareRect {
            x: "1".to_string(),
            y: "1".to_string(),
            width: "2".to_string(),
            height: "2".to_string(),
            fill: "#00ff00".to_string(),
        }),
        ..Draw::default()
    }));
    let surface = rasterize(&drawing, &RasterOptions::new(1.0)).expect("faithful raster");
    assert_eq!(pixel(&surface, 1, 1), [0, 255, 0, 255]);
    assert_eq!(pixel(&surface, 2, 2), [0, 255, 0, 255]);
    assert_eq!(pixel(&surface, 3, 3), [0, 0, 0, 0]);
}

#[test]
fn losses_are_recorded_not_silently_dropped() {
    // A pattern fill and an embedded image, plus a text run, in one drawing.
    let mut drawing = Drawing::new(canvas(10.0, 10.0));
    drawing.items.push(Item::Draw(Draw {
        paint: paint(
            Some(Fill {
                style: FillStyle::PatternRef {
                    id: "img-1-ref".to_string(),
                },
                #[cfg(feature = "gradients")]
                opacity: 1.0,
            }),
            None,
        ),
        ..rect_draw(0.0, 0.0, 2.0, 2.0, PathPaint::default())
    }));
    drawing.items.push(Item::Draw(Draw {
        body: DrawBody::Image(ImageDraw {
            raster: Raster {
                format: RasterFormat::Png,
                payload: vec![1, 2, 3],
            },
            arrangement: ImageArrangement::Calibrated {
                width: 2.0,
                height: 2.0,
                x: 0.0,
                y: 0.0,
            },
        }),
        ..Draw::default()
    }));
    drawing.items.push(Item::Draw(Draw {
        paint: paint(
            Some(Fill {
                style: FillStyle::HatchRef {
                    id: "hatch-1".to_string(),
                },
                #[cfg(feature = "gradients")]
                opacity: 1.0,
            }),
            Some(Stroke::NoneWithZeroWidth),
        ),
        ..rect_draw(3.0, 3.0, 2.0, 2.0, PathPaint::default())
    }));
    let report = rasterize(&drawing, &RasterOptions::new(1.0)).expect_err("lossy drawing is loud");
    let codes: Vec<&str> = report.entries().iter().map(|e| e.code.as_str()).collect();
    assert_eq!(codes, vec!["pattern-fill", "image", "hatch-fill"]);
    assert!(report
        .entries()
        .iter()
        .all(|entry| !entry.detail.is_empty()));
}

#[test]
fn invalid_inputs_are_reported() {
    let drawing = Drawing::new(canvas(10.0, 10.0));
    let report = rasterize(&drawing, &RasterOptions::new(0.0)).expect_err("zero scale");
    assert_eq!(report.entries()[0].code, "invalid-options");
    let report = rasterize(&drawing, &RasterOptions::new(f64::NAN)).expect_err("NaN scale");
    assert_eq!(report.entries()[0].code, "invalid-options");

    let empty = Drawing::new(canvas(0.0, 0.0));
    let report = rasterize(&empty, &RasterOptions::new(1.0)).expect_err("empty canvas");
    assert_eq!(report.entries()[0].code, "invalid-canvas");
}

#[cfg(feature = "gradients")]
#[test]
fn fill_opacity_and_run_opacity_are_applied() {
    let mut drawing = Drawing::new(canvas(10.0, 10.0));
    drawing.items.push(Item::Draw(Draw {
        paint: paint(Some(Fill::solid(RED).with_opacity(0.5)), None),
        ..rect_draw(0.0, 0.0, 10.0, 10.0, PathPaint::default())
    }));
    let surface = rasterize(&drawing, &RasterOptions::new(1.0)).expect("faithful raster");
    let [r, g, b, a] = pixel(&surface, 5, 5);
    assert_eq!((r, g, b), (255, 0, 0));
    assert!((a as i32 - 128).abs() <= 2, "half-opaque fill: {a}");

    // The run opacity multiplies the fill opacity.
    let mut drawing = Drawing::new(canvas(10.0, 10.0));
    drawing.items.push(Item::Draw(Draw {
        paint: PathPaint {
            fill: Some(Fill::solid(RED)),
            opacity: 0.5,
            ..PathPaint::default()
        },
        ..rect_draw(0.0, 0.0, 10.0, 10.0, PathPaint::default())
    }));
    let surface = rasterize(&drawing, &RasterOptions::new(1.0)).expect("faithful raster");
    let a = pixel(&surface, 5, 5)[3];
    assert!((a as i32 - 128).abs() <= 2, "half-opaque run: {a}");
}

#[cfg(feature = "gradients")]
#[test]
fn gradient_fill_is_a_loud_loss() {
    let gradient = eikogram::Gradient::linear(
        eikogram::GradientPoint::new(0.0, 0.0),
        eikogram::GradientPoint::new(1.0, 0.0),
        vec![
            eikogram::GradientStop::opaque(0.0, RED),
            eikogram::GradientStop::opaque(1.0, BLUE),
        ],
    );
    let mut drawing = Drawing::new(canvas(10.0, 10.0));
    drawing.items.push(Item::Draw(Draw {
        paint: paint(Some(Fill::gradient(gradient)), None),
        ..rect_draw(0.0, 0.0, 10.0, 10.0, PathPaint::default())
    }));
    let report = rasterize(&drawing, &RasterOptions::new(1.0)).expect_err("gradients are loud");
    assert_eq!(report.entries()[0].code, "gradient-fill");
}
