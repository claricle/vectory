//! The projection contract between a format model and the Eikogram Drawing
//! Model: the [`ToDrawing`] / [`FromDrawing`] traits and the [`LossReport`]
//! every projection carries (faithful or loud).
//!
//! A format model projects into the format-free drawing model and back
//! through one projection pair; the projection lives with its format model
//! (the `eikogram.rs` module of a `claricle-<format>` crate). The hub
//! composes projections through the super-model.

use std::fmt;

use crate::drawing::Drawing;

/// The report a projection carries: empty when faithful, one entry per loss
/// when loud. It doubles as the projection error: a projection that cannot
/// run answers with a report whose entry explains the failure.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct LossReport {
    entries: Vec<LossEntry>,
}

/// One recorded loss: a stable machine-readable code and a human-readable
/// detail.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct LossEntry {
    pub code: String,
    pub detail: String,
}

impl LossReport {
    /// The faithful report: nothing was lost.
    #[must_use]
    pub fn faithful() -> Self {
        LossReport {
            entries: Vec::new(),
        }
    }

    /// A one-entry report.
    #[must_use]
    pub fn loss(code: impl Into<String>, detail: impl Into<String>) -> Self {
        LossReport {
            entries: vec![LossEntry {
                code: code.into(),
                detail: detail.into(),
            }],
        }
    }

    /// Whether the projection lost nothing.
    #[must_use]
    pub fn is_faithful(&self) -> bool {
        self.entries.is_empty()
    }

    /// The recorded losses in order.
    #[must_use]
    pub fn entries(&self) -> &[LossEntry] {
        &self.entries
    }

    /// Records one loss.
    pub fn push(&mut self, code: impl Into<String>, detail: impl Into<String>) {
        self.entries.push(LossEntry {
            code: code.into(),
            detail: detail.into(),
        });
    }

    /// Merges another report's losses into this one.
    pub fn merge(&mut self, other: LossReport) {
        self.entries.extend(other.entries);
    }
}

impl fmt::Display for LossReport {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        if self.entries.is_empty() {
            return write!(f, "faithful projection");
        }
        for (index, entry) in self.entries.iter().enumerate() {
            if index > 0 {
                write!(f, "; ")?;
            }
            write!(f, "{}: {}", entry.code, entry.detail)?;
        }
        Ok(())
    }
}

impl std::error::Error for LossReport {}

/// Projects a format model into the format-free Eikogram Drawing Model.
pub trait ToDrawing {
    /// Projects into a drawing, reporting any loss.
    ///
    /// # Errors
    ///
    /// Returns a [`LossReport`] describing why the projection could not run.
    fn to_drawing(&self) -> Result<Drawing, LossReport>;
}

/// Projects the Eikogram Drawing Model into a format model.
pub trait FromDrawing: Sized {
    /// Builds the format model from a drawing, reporting any loss.
    ///
    /// # Errors
    ///
    /// Returns a [`LossReport`] describing why the projection could not run.
    fn from_drawing(drawing: &Drawing) -> Result<Self, LossReport>;
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn faithful_report_is_empty() {
        let report = LossReport::faithful();
        assert!(report.is_faithful());
        assert!(report.entries().is_empty());
        assert_eq!(report, LossReport::default());
        assert_eq!(report.to_string(), "faithful projection");
    }

    #[test]
    fn loss_report_records_and_merges() {
        let mut report = LossReport::loss("unsupported-element", "filter dropped");
        assert!(!report.is_faithful());
        report.push("clip", "clip approximated");
        let mut other = LossReport::faithful();
        other.push("font", "font substituted");
        report.merge(other);
        assert_eq!(report.entries().len(), 3);
        assert_eq!(report.entries()[0].code, "unsupported-element");
        assert_eq!(report.entries()[2].detail, "font substituted");
        let text = report.to_string();
        assert!(
            text.contains("unsupported-element: filter dropped"),
            "{text}"
        );
        assert!(text.contains("font: font substituted"), "{text}");
    }
}
