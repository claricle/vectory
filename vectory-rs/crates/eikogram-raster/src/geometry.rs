//! Geometry conversion: Eikogram shape and path geometry into tiny-skia paths.
//!
//! Every coordinate is converted from the model's `f64` to the engine's `f32`
//! without changing its space: the walker supplies the transform from record
//! coordinates to output pixels.

use eikogram::{
    ArcForm, ArcKind, DeviceRect, PathDraw, PathGeometry, PathProgram, Segment, ShapeKind,
};
use tiny_skia::{Path, PathBuilder, Rect};

/// The cubic control offset of a quarter circle (`4/3 * tan(pi/8)`).
const KAPPA: f64 = 0.552_284_749_830_793_6;

fn coord(value: f64) -> Option<f32> {
    if !value.is_finite() {
        return None;
    }
    let value = value as f32;
    value.is_finite().then_some(value)
}

fn ordered(a: f64, b: f64) -> (f64, f64) {
    if a <= b {
        (a, b)
    } else {
        (b, a)
    }
}

/// The path for an axis-aligned rectangle given by its corners.
pub(crate) fn rect_path_f64(left: f64, top: f64, right: f64, bottom: f64) -> Option<Path> {
    if !(right > left && bottom > top) {
        return None;
    }
    let rect = Rect::from_ltrb(coord(left)?, coord(top)?, coord(right)?, coord(bottom)?)?;
    let mut builder = PathBuilder::new();
    builder.push_rect(rect);
    builder.finish()
}

/// The path for a device-space rectangle (normalised to its corner order).
/// Returns `None` when the rectangle has no area.
pub(crate) fn rect_path(rect: DeviceRect) -> Option<Path> {
    let (left, right) = ordered(rect.left as f64, rect.right as f64);
    let (top, bottom) = ordered(rect.top as f64, rect.bottom as f64);
    rect_path_f64(left, top, right, bottom)
}

/// The path for a [`ShapeKind`] (rect, rounded rect, ellipse).
pub(crate) fn shape_path(kind: ShapeKind) -> Option<Path> {
    match kind {
        ShapeKind::Rect {
            x,
            y,
            width,
            height,
        } => {
            let (left, right) = ordered(x, x + width);
            let (top, bottom) = ordered(y, y + height);
            rect_path_f64(left, top, right, bottom)
        }
        ShapeKind::RoundedRect {
            x,
            y,
            width,
            height,
            rx,
            ry,
        } => rounded_rect_path(x, y, width, height, rx, ry),
        ShapeKind::Ellipse { cx, cy, rx, ry } => ellipse_path(cx, cy, rx, ry),
    }
}

fn rounded_rect_path(x: f64, y: f64, width: f64, height: f64, rx: f64, ry: f64) -> Option<Path> {
    let (left, right) = ordered(x, x + width);
    let (top, bottom) = ordered(y, y + height);
    let w = right - left;
    let h = bottom - top;
    if !(w > 0.0 && h > 0.0) {
        return None;
    }
    // SVG clamps a corner radius to half the side it spans.
    let rx = rx.abs().min(w / 2.0);
    let ry = ry.abs().min(h / 2.0);
    if rx == 0.0 || ry == 0.0 {
        return rect_path_f64(left, top, right, bottom);
    }
    let mut builder = PathBuilder::new();
    builder.move_to(coord(left + rx)?, coord(top)?);
    builder.line_to(coord(right - rx)?, coord(top)?);
    builder.cubic_to(
        coord(right - rx + KAPPA * rx)?,
        coord(top)?,
        coord(right)?,
        coord(top + ry - KAPPA * ry)?,
        coord(right)?,
        coord(top + ry)?,
    );
    builder.line_to(coord(right)?, coord(bottom - ry)?);
    builder.cubic_to(
        coord(right)?,
        coord(bottom - ry + KAPPA * ry)?,
        coord(right - rx + KAPPA * rx)?,
        coord(bottom)?,
        coord(right - rx)?,
        coord(bottom)?,
    );
    builder.line_to(coord(left + rx)?, coord(bottom)?);
    builder.cubic_to(
        coord(left + rx - KAPPA * rx)?,
        coord(bottom)?,
        coord(left)?,
        coord(bottom - ry + KAPPA * ry)?,
        coord(left)?,
        coord(bottom - ry)?,
    );
    builder.line_to(coord(left)?, coord(top + ry)?);
    builder.cubic_to(
        coord(left)?,
        coord(top + ry - KAPPA * ry)?,
        coord(left + rx - KAPPA * rx)?,
        coord(top)?,
        coord(left + rx)?,
        coord(top)?,
    );
    builder.close();
    builder.finish()
}

fn ellipse_path(cx: f64, cy: f64, rx: f64, ry: f64) -> Option<Path> {
    let rx = rx.abs();
    let ry = ry.abs();
    if !(rx > 0.0 && ry > 0.0) {
        return None;
    }
    let oval = Rect::from_ltrb(
        coord(cx - rx)?,
        coord(cy - ry)?,
        coord(cx + rx)?,
        coord(cy + ry)?,
    )?;
    let mut builder = PathBuilder::new();
    builder.push_oval(oval);
    builder.finish()
}

/// The path for a [`PathDraw`]: the carried geometry, or the carried circular
/// arc form when the geometry is empty (the native arc family carries its
/// resolved arc parameters in the program instead of segments). A closed
/// path program closes the contours it declares closed (an SVG polygon
/// carries no explicit `Close` segment in its geometry).
pub(crate) fn path_draw(draw: &PathDraw) -> Option<Path> {
    if draw.geometry.segments.is_empty() {
        if let Some(PathProgram::Circular(arc)) = &draw.program {
            return circular_arc_path(arc);
        }
        return None;
    }
    let closure = match draw.program {
        Some(PathProgram::Polygon) => Closure::Whole,
        Some(PathProgram::MultiContour { closed: true }) => Closure::PerSubpath,
        _ => Closure::None,
    };
    geometry_path_with_closure(&draw.geometry, closure)
}

enum Closure {
    None,
    Whole,
    PerSubpath,
}

/// The path for a [`PathGeometry`] segment list.
pub(crate) fn geometry_path(geometry: &PathGeometry) -> Option<Path> {
    geometry_path_with_closure(geometry, Closure::None)
}

fn geometry_path_with_closure(geometry: &PathGeometry, closure: Closure) -> Option<Path> {
    let mut builder = PathBuilder::new();
    let mut started = false;
    let mut current = (0.0_f64, 0.0_f64);
    let mut subpath_start = current;
    let mut emitted = false;
    for segment in &geometry.segments {
        match *segment {
            Segment::MoveTo { x, y } => {
                if matches!(closure, Closure::PerSubpath) && started {
                    builder.close();
                }
                builder.move_to(coord(x)?, coord(y)?);
                current = (x, y);
                subpath_start = current;
                started = true;
                emitted = true;
            }
            Segment::LineTo { x, y } => {
                if !started {
                    builder.move_to(coord(current.0)?, coord(current.1)?);
                    started = true;
                }
                builder.line_to(coord(x)?, coord(y)?);
                current = (x, y);
                emitted = true;
            }
            Segment::CubicTo {
                x1,
                y1,
                x2,
                y2,
                x,
                y,
            } => {
                if !started {
                    builder.move_to(coord(current.0)?, coord(current.1)?);
                    started = true;
                }
                builder.cubic_to(
                    coord(x1)?,
                    coord(y1)?,
                    coord(x2)?,
                    coord(y2)?,
                    coord(x)?,
                    coord(y)?,
                );
                current = (x, y);
                emitted = true;
            }
            Segment::ArcTo {
                rx,
                ry,
                rotation,
                large,
                sweep,
                x,
                y,
            } => {
                if !started {
                    builder.move_to(coord(current.0)?, coord(current.1)?);
                    started = true;
                }
                append_arc(
                    &mut builder,
                    current,
                    (x, y),
                    rx,
                    ry,
                    rotation,
                    large,
                    sweep,
                )?;
                current = (x, y);
                emitted = true;
            }
            Segment::Close => {
                builder.close();
                started = false;
                current = subpath_start;
            }
        }
    }
    if emitted && started && matches!(closure, Closure::Whole | Closure::PerSubpath) {
        builder.close();
    }
    if !emitted {
        return None;
    }
    builder.finish()
}

/// The path for a native circular arc form (the resolved arc/chord/pie
/// family): an open arc, a closed chord, or a pie slice closing through the
/// box centre.
pub(crate) fn circular_arc_path(arc: &ArcForm) -> Option<Path> {
    let (left, right) = ordered(arc.arc_box.left as f64, arc.arc_box.right as f64);
    let (top, bottom) = ordered(arc.arc_box.top as f64, arc.arc_box.bottom as f64);
    let rx = (right - left) / 2.0;
    let ry = (bottom - top) / 2.0;
    if !(rx > 0.0 && ry > 0.0) {
        return None;
    }
    let center = ((left + right) / 2.0, (top + bottom) / 2.0);
    let start = (arc.start.x as f64, arc.start.y as f64);
    let end = (arc.end.x as f64, arc.end.y as f64);
    let mut builder = PathBuilder::new();
    builder.move_to(coord(start.0)?, coord(start.1)?);
    append_arc(
        &mut builder,
        start,
        end,
        rx,
        ry,
        0.0,
        arc.clockwise,
        arc.clockwise,
    )?;
    match arc.kind {
        ArcKind::Arc => {}
        ArcKind::Chord => builder.close(),
        ArcKind::Pie => {
            builder.line_to(coord(center.0)?, coord(center.1)?);
            builder.close();
        }
    }
    builder.finish()
}

/// Appends the cubic approximation of an SVG endpoint-parameterised elliptical
/// arc from `from` to `to` to `builder`.
///
/// Returns `None` when a coordinate is not finite.
#[allow(clippy::too_many_arguments)]
fn append_arc(
    builder: &mut PathBuilder,
    from: (f64, f64),
    to: (f64, f64),
    rx: f64,
    ry: f64,
    rotation_degrees: f64,
    large_arc: bool,
    sweep: bool,
) -> Option<()> {
    let (x0, y0) = from;
    let (x1, y1) = to;
    if ![x0, y0, x1, y1, rx, ry, rotation_degrees]
        .iter()
        .all(|value| value.is_finite())
    {
        return None;
    }
    let mut rx = rx.abs();
    let mut ry = ry.abs();
    if (x0 - x1).abs() < 1e-12 && (y0 - y1).abs() < 1e-12 {
        return Some(());
    }
    if rx == 0.0 || ry == 0.0 {
        // Degenerate radii: the arc is a straight line.
        builder.line_to(coord(x1)?, coord(y1)?);
        return Some(());
    }
    let phi = rotation_degrees.to_radians();
    let (sin_phi, cos_phi) = phi.sin_cos();
    let dx2 = (x0 - x1) / 2.0;
    let dy2 = (y0 - y1) / 2.0;
    let x1p = cos_phi * dx2 + sin_phi * dy2;
    let y1p = -sin_phi * dx2 + cos_phi * dy2;
    // Scale the radii up when they are too small to span the endpoints.
    let lambda = (x1p * x1p) / (rx * rx) + (y1p * y1p) / (ry * ry);
    if lambda > 1.0 {
        let scale = lambda.sqrt();
        rx *= scale;
        ry *= scale;
    }
    let rx_sq = rx * rx;
    let ry_sq = ry * ry;
    let x1p_sq = x1p * x1p;
    let y1p_sq = y1p * y1p;
    let numerator = rx_sq * ry_sq - rx_sq * y1p_sq - ry_sq * x1p_sq;
    let denominator = rx_sq * y1p_sq + ry_sq * x1p_sq;
    let sign = if large_arc == sweep { -1.0 } else { 1.0 };
    let coefficient = sign * (numerator.max(0.0) / denominator).sqrt();
    let cxp = coefficient * rx * y1p / ry;
    let cyp = -coefficient * ry * x1p / rx;
    let center_x = cos_phi * cxp - sin_phi * cyp + (x0 + x1) / 2.0;
    let center_y = sin_phi * cxp + cos_phi * cyp + (y0 + y1) / 2.0;

    let angle = |ux: f64, uy: f64, vx: f64, vy: f64| (ux * vy - uy * vx).atan2(ux * vx + uy * vy);
    let ux = (x1p - cxp) / rx;
    let uy = (y1p - cyp) / ry;
    let vx = (-x1p - cxp) / rx;
    let vy = (-y1p - cyp) / ry;
    let theta = angle(1.0, 0.0, ux, uy);
    let mut delta = angle(ux, uy, vx, vy);
    if !sweep && delta > 0.0 {
        delta -= std::f64::consts::TAU;
    } else if sweep && delta < 0.0 {
        delta += std::f64::consts::TAU;
    }

    let segments = (delta.abs() / std::f64::consts::FRAC_PI_2).ceil().max(1.0) as usize;
    let step = delta / segments as f64;
    let alpha = (4.0 / 3.0) * (step / 4.0).tan();
    let point = |t: f64| {
        let (sin_t, cos_t) = t.sin_cos();
        (
            center_x + cos_phi * rx * cos_t - sin_phi * ry * sin_t,
            center_y + sin_phi * rx * cos_t + cos_phi * ry * sin_t,
        )
    };
    let tangent = |t: f64| {
        let (sin_t, cos_t) = t.sin_cos();
        (
            -cos_phi * rx * sin_t - sin_phi * ry * cos_t,
            -sin_phi * rx * sin_t + cos_phi * ry * cos_t,
        )
    };
    for index in 0..segments {
        let t1 = theta + step * index as f64;
        let t2 = if index + 1 == segments {
            theta + delta
        } else {
            t1 + step
        };
        let (p1x, p1y) = point(t1);
        let (p2x, p2y) = if index + 1 == segments {
            (x1, y1)
        } else {
            point(t2)
        };
        let (d1x, d1y) = tangent(t1);
        let (d2x, d2y) = tangent(t2);
        builder.cubic_to(
            coord(p1x + alpha * d1x)?,
            coord(p1y + alpha * d1y)?,
            coord(p2x - alpha * d2x)?,
            coord(p2y - alpha * d2y)?,
            coord(p2x)?,
            coord(p2y)?,
        );
    }
    Some(())
}
