//! SVG gradient definition parsing: `<linearGradient>` / `<radialGradient>`
//! elements and their `<stop>` children, resolved (with `href` inheritance)
//! into the format-free [`eikogram::Gradient`] vocabulary.
//!
//! The parser is faithful-or-loud: every form it cannot carry (an unknown
//! unit or spread keyword, a non-colour stop colour, a circular `href`
//! chain, a reference to a non-gradient element, a malformed coordinate) is
//! an error, never a silent drop.

use std::collections::HashMap;

use eikogram::{
    Color, Gradient, GradientKind, GradientPoint, GradientSpread, GradientStop, GradientUnits,
    Matrix,
};

use crate::eikogram::color::SvgColor;

/// The parsed gradient definitions, keyed by their `id` attribute.
pub type GradientTable = HashMap<String, Gradient>;

/// Scans the document for gradient definitions and resolves each one to a
/// [`Gradient`]. `viewport` is the root viewport `[width, height]`, used to
/// resolve percentage coordinates of `userSpaceOnUse` gradients.
///
/// # Errors
///
/// Fails on a malformed or unrepresentable gradient definition.
pub fn parse_gradients(
    document: &crate::Document,
    viewport: [f64; 2],
) -> Result<GradientTable, String> {
    let mut nodes: HashMap<String, &crate::Element> = HashMap::new();
    for element in document.elements() {
        let name = element.local_name();
        if name != "linearGradient" && name != "radialGradient" {
            continue;
        }
        let Some(id) = element.attribute("id") else {
            continue;
        };
        nodes.insert(id.to_string(), element);
    }
    let mut resolved: HashMap<String, Gradient> = HashMap::new();
    let ids: Vec<String> = nodes.keys().cloned().collect();
    for id in ids {
        let mut stack = Vec::new();
        let gradient = resolve(&id, &nodes, &mut resolved, &mut stack, viewport)?;
        resolved.insert(id, gradient);
    }
    Ok(resolved)
}

fn resolve(
    id: &str,
    nodes: &HashMap<String, &crate::Element>,
    resolved: &mut HashMap<String, Gradient>,
    stack: &mut Vec<String>,
    viewport: [f64; 2],
) -> Result<Gradient, String> {
    if let Some(gradient) = resolved.get(id) {
        return Ok(gradient.clone());
    }
    let Some(node) = nodes.get(id).copied() else {
        return Err(format!("unknown gradient reference #{id}"));
    };
    if stack.iter().any(|seen| seen == id) {
        return Err(format!("circular gradient href chain at #{id}"));
    }
    stack.push(id.to_string());
    let linear = node.local_name() == "linearGradient";
    let partial = parse_partial(node, linear)?;
    let merged = match href_target(node) {
        Some(base_id) => {
            let Some(base_node) = nodes.get(base_id.as_str()).copied() else {
                return Err(format!(
                    "gradient #{id} inherits from an unknown gradient #{base_id}"
                ));
            };
            let base_linear = base_node.local_name() == "linearGradient";
            let base = resolve(&base_id, nodes, resolved, stack, viewport)?;
            if base_linear == linear {
                merge(&partial_of(&base), partial)
            } else {
                // Across linear/radial kinds only the shared facts (units,
                // spread, transform, stops) are inherited; each kind's
                // coordinates are its own.
                merge(&shared_of(&base), partial)
            }
        }
        None => partial,
    };
    stack.pop();
    let gradient = finish(merged, linear, viewport)?;
    resolved.insert(id.to_string(), gradient.clone());
    Ok(gradient)
}

/// The gradient an `href`/`xlink:href` attribute names (a `#id` fragment).
fn href_target(node: &crate::Element) -> Option<String> {
    let value = node
        .attribute("href")
        .or_else(|| node.attribute("xlink:href"))?;
    let trimmed = value.trim();
    let id = trimmed.strip_prefix('#')?;
    (!id.is_empty()).then(|| id.to_string())
}

/// A partially parsed gradient: every field is optional until inheritance
/// and defaults are applied.
#[derive(Clone, Debug)]
struct Partial {
    units: Option<GradientUnits>,
    spread: Option<GradientSpread>,
    transform: Option<Option<Matrix>>,
    /// Linear coordinates `(x1, y1, x2, y2)`.
    linear: Option<[Option<Coord>; 4]>,
    /// Radial coordinates `(cx, cy, r)`.
    radial: Option<[Option<Coord>; 3]>,
    focal: Option<[Option<Coord>; 2]>,
    focal_radius: Option<Coord>,
    stops: Option<Vec<GradientStop>>,
}

/// A raw gradient coordinate: a plain number or a percentage.
#[derive(Clone, Copy, Debug, PartialEq)]
enum Coord {
    Number(f64),
    Percent(f64),
}

fn parse_partial(node: &crate::Element, linear: bool) -> Result<Partial, String> {
    let units = match node.attribute("gradientUnits") {
        None | Some("objectBoundingBox") => None,
        Some("userSpaceOnUse") => Some(GradientUnits::UserSpaceOnUse),
        Some(other) => return Err(format!("unsupported gradientUnits {other:?}")),
    };
    let spread = match node.attribute("spreadMethod") {
        None | Some("pad") => None,
        Some("reflect") => Some(GradientSpread::Reflect),
        Some("repeat") => Some(GradientSpread::Repeat),
        Some(other) => return Err(format!("unsupported spreadMethod {other:?}")),
    };
    let transform = match node.attribute("gradientTransform") {
        Some(value) => Some(Some(crate::eikogram::transform::parse(Some(value))?)),
        None => None,
    };
    let (linear_axes, radial_axes, focal, focal_radius) = if linear {
        (
            Some([
                optional_coord(node.attribute("x1"))?,
                optional_coord(node.attribute("y1"))?,
                optional_coord(node.attribute("x2"))?,
                optional_coord(node.attribute("y2"))?,
            ]),
            None,
            None,
            None,
        )
    } else {
        (
            None,
            Some([
                optional_coord(node.attribute("cx"))?,
                optional_coord(node.attribute("cy"))?,
                optional_coord(node.attribute("r"))?,
            ]),
            Some([
                optional_coord(node.attribute("fx"))?,
                optional_coord(node.attribute("fy"))?,
            ]),
            optional_coord(node.attribute("fr"))?,
        )
    };
    let stops = parse_stops(node)?;
    Ok(Partial {
        units,
        spread,
        transform,
        linear: linear_axes,
        radial: radial_axes,
        focal,
        focal_radius,
        stops,
    })
}

/// A `Partial` view of an already-resolved gradient (its resolved values
/// become the inherited base of an `href` child).
fn partial_of(gradient: &Gradient) -> Partial {
    let mut partial = Partial {
        units: Some(gradient.units),
        spread: Some(gradient.spread),
        transform: Some(gradient.transform),
        linear: None,
        radial: None,
        focal: None,
        focal_radius: None,
        stops: Some(gradient.stops.clone()),
    };
    match &gradient.kind {
        GradientKind::Linear { start, end } => {
            partial.linear = Some([
                Some(Coord::Number(start.x)),
                Some(Coord::Number(start.y)),
                Some(Coord::Number(end.x)),
                Some(Coord::Number(end.y)),
            ]);
        }
        GradientKind::Radial {
            center,
            radius,
            focal,
            focal_radius,
        } => {
            partial.radial = Some([
                Some(Coord::Number(center.x)),
                Some(Coord::Number(center.y)),
                Some(Coord::Number(*radius)),
            ]);
            if let Some(focal) = focal {
                partial.focal = Some([Some(Coord::Number(focal.x)), Some(Coord::Number(focal.y))]);
            }
            partial.focal_radius = focal_radius.map(Coord::Number);
        }
    }
    partial
}

/// The kind-independent fields of a resolved gradient (the inherited base
/// for an `href` across linear/radial kinds).
fn shared_of(gradient: &Gradient) -> Partial {
    Partial {
        units: Some(gradient.units),
        spread: Some(gradient.spread),
        transform: Some(gradient.transform),
        linear: None,
        radial: None,
        focal: None,
        focal_radius: None,
        stops: Some(gradient.stops.clone()),
    }
}

/// The child's present fields override the inherited base.
fn merge(base: &Partial, child: Partial) -> Partial {
    Partial {
        units: child.units.or(base.units),
        spread: child.spread.or(base.spread),
        transform: child.transform.or(base.transform),
        linear: merge_coords(base.linear.as_ref(), child.linear),
        radial: merge_coords(base.radial.as_ref(), child.radial),
        focal: merge_coords(base.focal.as_ref(), child.focal),
        focal_radius: child.focal_radius.or(base.focal_radius),
        stops: match child.stops {
            Some(stops) if !stops.is_empty() => Some(stops),
            _ => base.stops.clone(),
        },
    }
}

fn merge_coords<const N: usize>(
    base: Option<&[Option<Coord>; N]>,
    child: Option<[Option<Coord>; N]>,
) -> Option<[Option<Coord>; N]> {
    match (base, child) {
        (Some(base), Some(child)) => {
            let mut merged = *base;
            for (index, value) in child.into_iter().enumerate() {
                if value.is_some() {
                    merged[index] = value;
                }
            }
            Some(merged)
        }
        (Some(base), None) => Some(*base),
        (None, child) => child,
    }
}

fn finish(partial: Partial, linear: bool, viewport: [f64; 2]) -> Result<Gradient, String> {
    let units = partial.units.unwrap_or(GradientUnits::ObjectBoundingBox);
    let spread = partial.spread.unwrap_or(GradientSpread::Pad);
    let transform = partial.transform.flatten();
    let stops = partial.stops.unwrap_or_default();
    let kind = if linear {
        let [x1, y1, x2, y2] = partial.linear.unwrap_or([None; 4]);
        GradientKind::Linear {
            start: GradientPoint::new(
                resolve_coord(x1.unwrap_or(Coord::Percent(0.0)), units, viewport, Axis::X)?,
                resolve_coord(y1.unwrap_or(Coord::Percent(0.0)), units, viewport, Axis::Y)?,
            ),
            end: GradientPoint::new(
                resolve_coord(
                    x2.unwrap_or(Coord::Percent(100.0)),
                    units,
                    viewport,
                    Axis::X,
                )?,
                resolve_coord(y2.unwrap_or(Coord::Percent(0.0)), units, viewport, Axis::Y)?,
            ),
        }
    } else {
        let [cx, cy, r] = partial.radial.unwrap_or([None; 3]);
        let center = GradientPoint::new(
            resolve_coord(cx.unwrap_or(Coord::Percent(50.0)), units, viewport, Axis::X)?,
            resolve_coord(cy.unwrap_or(Coord::Percent(50.0)), units, viewport, Axis::Y)?,
        );
        let radius = resolve_coord(
            r.unwrap_or(Coord::Percent(50.0)),
            units,
            viewport,
            Axis::Diagonal,
        )?;
        let focal = match partial.focal {
            Some([fx, fy]) if fx.is_some() || fy.is_some() => Some(GradientPoint::new(
                resolve_coord(
                    fx.unwrap_or(Coord::Number(center.x)),
                    units,
                    viewport,
                    Axis::X,
                )?,
                resolve_coord(
                    fy.unwrap_or(Coord::Number(center.y)),
                    units,
                    viewport,
                    Axis::Y,
                )?,
            )),
            _ => None,
        };
        let focal_radius = match partial.focal_radius {
            Some(value) => Some(resolve_coord(value, units, viewport, Axis::Diagonal)?),
            None => None,
        };
        GradientKind::Radial {
            center,
            radius,
            focal,
            focal_radius,
        }
    };
    Ok(Gradient {
        kind,
        units,
        spread,
        transform,
        stops,
    })
}

#[derive(Clone, Copy)]
enum Axis {
    X,
    Y,
    Diagonal,
}

fn resolve_coord(
    coord: Coord,
    units: GradientUnits,
    viewport: [f64; 2],
    axis: Axis,
) -> Result<f64, String> {
    match (coord, units) {
        (Coord::Number(value), _) => {
            if value.is_finite() {
                Ok(value)
            } else {
                Err("gradient coordinate is not finite".to_string())
            }
        }
        (Coord::Percent(percent), GradientUnits::ObjectBoundingBox) => Ok(percent / 100.0),
        (Coord::Percent(percent), GradientUnits::UserSpaceOnUse) => {
            let extent = match axis {
                Axis::X => viewport[0],
                Axis::Y => viewport[1],
                Axis::Diagonal => {
                    (viewport[0] * viewport[0] + viewport[1] * viewport[1]).sqrt()
                        / std::f64::consts::SQRT_2
                }
            };
            Ok(percent / 100.0 * extent)
        }
    }
}

fn optional_coord(value: Option<&str>) -> Result<Option<Coord>, String> {
    match value {
        None => Ok(None),
        Some(text) => parse_coord(text).map(Some),
    }
}

fn parse_coord(text: &str) -> Result<Coord, String> {
    let trimmed = text.trim();
    if let Some(percent) = trimmed.strip_suffix('%') {
        let value = percent
            .trim()
            .parse::<f64>()
            .map_err(|_| format!("malformed gradient coordinate {text:?}"))?;
        return Ok(Coord::Percent(value));
    }
    let value = trimmed
        .parse::<f64>()
        .map_err(|_| format!("malformed gradient coordinate {text:?}"))?;
    Ok(Coord::Number(value))
}

fn parse_stops(node: &crate::Element) -> Result<Option<Vec<GradientStop>>, String> {
    let mut stops = Vec::new();
    let mut any = false;
    for child in node.child_elements() {
        if child.local_name() != "stop" {
            continue;
        }
        any = true;
        stops.push(parse_stop(child)?);
    }
    Ok(any.then_some(stops))
}

fn parse_stop(node: &crate::Element) -> Result<GradientStop, String> {
    let style = StyleAttributes::parse(node.attribute("style"));
    let offset_text = node.attribute("offset").unwrap_or("0");
    let offset = match parse_coord(offset_text)? {
        Coord::Number(value) => value,
        Coord::Percent(value) => value / 100.0,
    };
    let color_text = node
        .attribute("stop-color")
        .map(str::to_string)
        .or_else(|| style.get("stop-color"));
    let color = match SvgColor::parse(color_text.as_deref()) {
        Ok(SvgColor::Rgb { red, green, blue }) => Color::new(red, green, blue),
        Ok(SvgColor::Null) => return Err("gradient stop colour is null".to_string()),
        Err(message) => return Err(message),
    };
    let opacity_text = node
        .attribute("stop-opacity")
        .map(str::to_string)
        .or_else(|| style.get("stop-opacity"));
    let alpha = match opacity_text {
        Some(text) => text
            .trim()
            .parse::<f32>()
            .map_err(|_| format!("malformed stop-opacity {text:?}"))?,
        None => 1.0,
    };
    Ok(GradientStop {
        offset: offset.clamp(0.0, 1.0),
        color,
        alpha: alpha.clamp(0.0, 1.0),
    })
}

/// The `key:value;...` pairs of a `style` attribute.
struct StyleAttributes(HashMap<String, String>);

impl StyleAttributes {
    fn parse(value: Option<&str>) -> Self {
        let mut map = HashMap::new();
        if let Some(value) = value {
            for declaration in value.split(';') {
                let Some((key, value)) = declaration.split_once(':') else {
                    continue;
                };
                map.insert(key.trim().to_string(), value.trim().to_string());
            }
        }
        StyleAttributes(map)
    }

    fn get(&self, key: &str) -> Option<String> {
        self.0.get(key).cloned()
    }
}
