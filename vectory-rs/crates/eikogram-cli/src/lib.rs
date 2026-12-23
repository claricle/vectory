//! # eikogram-cli — the `eikogram` command
//!
//! The vector-family command-line tool (eikogram/eikogram-svg-ruby#177).
//! `eikogram validate FILE...` detects a file's format from its bytes
//! (SVG, PDF, CGM, EMF, PostScript/EPS) and runs the Rust validator the
//! family crates provide for it:
//!
//! | format | Rust validator | profiles |
//! |---|---|---|
//! | `pdf` | `eikogram-pdf::conformance` | `pdfa4`, `pdfua2`, `wtpdf` |
//! | `cgm` | `eikogram-cgm::webcgm` (WebCGM 2.1) | `webcgm21` |
//! | `svg` | none yet — the Ruby gem `eikogram-svg-conform` | — |
//! | `emf` | none yet — the Ruby gem `eikogram-emf` | — |
//! | `postscript` | none yet — the Ruby gem `eikogram-postscript` | — |
//!
//! Where no Rust validator exists the report says `no_validator` — it
//! never pretends success — includes the parse-level check, and the
//! command exits 2.
//!
//! ## Exit codes
//!
//! * `0` — every file validated conformant (warnings do not fail a file)
//! * `1` — at least one file is nonconformant
//! * `2` — the command could not validate: usage error, unreadable file,
//!   undetected format, unknown profile, or no Rust validator for the format

use std::fmt::Write as _;

/// The vector formats the CLI detects from content.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Format {
    Svg,
    Pdf,
    Cgm,
    Emf,
    PostScript,
}

impl Format {
    /// Every format, in the order `eikogram formats` prints them.
    pub const ALL: [Format; 5] = [
        Format::Svg,
        Format::Pdf,
        Format::Cgm,
        Format::Emf,
        Format::PostScript,
    ];

    /// The format's report name.
    #[must_use]
    pub fn name(self) -> &'static str {
        match self {
            Format::Svg => "svg",
            Format::Pdf => "pdf",
            Format::Cgm => "cgm",
            Format::Emf => "emf",
            Format::PostScript => "postscript",
        }
    }

    /// The file extensions the format commonly carries.
    #[must_use]
    pub fn extensions(self) -> &'static [&'static str] {
        match self {
            Format::Svg => &["svg"],
            Format::Pdf => &["pdf"],
            Format::Cgm => &["cgm"],
            Format::Emf => &["emf"],
            Format::PostScript => &["ps", "eps"],
        }
    }

    /// The family crate that provides the Rust validator, when one exists.
    #[must_use]
    pub fn rust_validator(self) -> Option<&'static str> {
        match self {
            Format::Pdf => Some("eikogram-pdf conformance"),
            Format::Cgm => Some("eikogram-cgm webcgm"),
            Format::Svg | Format::Emf | Format::PostScript => None,
        }
    }

    /// The Rust crate's name (or the crate that carries the validator).
    #[must_use]
    pub fn rust_crate(self) -> &'static str {
        match self {
            Format::Svg => "eikogram-svg",
            Format::Pdf => "eikogram-pdf",
            Format::Cgm => "eikogram-cgm",
            Format::Emf => "eikogram-emf",
            Format::PostScript => "eikogram-postscript",
        }
    }

    /// The Ruby gem that carries this format's validator.
    #[must_use]
    pub fn ruby_validator(self) -> &'static str {
        match self {
            Format::Svg => "eikogram-svg-conform",
            Format::Pdf => "eikogram-pdf",
            Format::Cgm => "eikogram-cgm",
            Format::Emf => "eikogram-emf",
            Format::PostScript => "eikogram-postscript",
        }
    }
}

/// One named conformance profile a Rust validator accepts.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Profile {
    pub format: Format,
    pub name: &'static str,
    pub description: &'static str,
}

/// Every profile the Rust validators expose.
pub const PROFILES: [Profile; 4] = [
    Profile {
        format: Format::Pdf,
        name: "pdfa4",
        description: "PDF/A-4 (ISO 19005-4:2020)",
    },
    Profile {
        format: Format::Pdf,
        name: "pdfua2",
        description: "PDF/UA-2 (ISO 14289-2:2024)",
    },
    Profile {
        format: Format::Pdf,
        name: "wtpdf",
        description: "WTPDF 1.0 (Well-Tagged PDF)",
    },
    Profile {
        format: Format::Cgm,
        name: "webcgm21",
        description: "WebCGM 2.1 profile of ISO/IEC 8632",
    },
];

/// The profile `name` for `format`, if the Rust validators define it.
#[must_use]
pub fn profile_for(format: Format, name: &str) -> Option<&'static Profile> {
    PROFILES
        .iter()
        .find(|profile| profile.format == format && profile.name == name)
}

/// How serious one diagnostic is.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Severity {
    Error,
    Warning,
}

impl Severity {
    #[must_use]
    pub fn name(self) -> &'static str {
        match self {
            Severity::Error => "error",
            Severity::Warning => "warning",
        }
    }
}

/// One validator (or parse) diagnostic.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Diagnostic {
    pub code: String,
    pub severity: Severity,
    pub message: String,
    /// Byte offset of the finding, when the validator reports one.
    pub offset: Option<usize>,
}

/// The verdict for one file.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Status {
    /// The validator ran and reported no errors.
    Conformant,
    /// The validator ran and reported at least one error.
    Nonconformant,
    /// The format was detected but Rust has no validator for it.
    NoValidator,
    /// The file could not be validated at all (I/O, undetected format,
    /// unknown profile).
    Error,
}

impl Status {
    #[must_use]
    pub fn name(self) -> &'static str {
        match self {
            Status::Conformant => "conformant",
            Status::Nonconformant => "nonconformant",
            Status::NoValidator => "no_validator",
            Status::Error => "error",
        }
    }

    #[must_use]
    pub fn exit_code(self) -> u8 {
        match self {
            Status::Conformant => 0,
            Status::Nonconformant => 1,
            Status::NoValidator | Status::Error => 2,
        }
    }
}

/// The report for one validated file.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct FileReport {
    pub path: String,
    pub format: Option<Format>,
    pub profile: Option<String>,
    pub status: Status,
    pub diagnostics: Vec<Diagnostic>,
    /// Why the report says what it says (error cause, no-validator note).
    pub note: Option<String>,
}

impl FileReport {
    /// A report for a file whose validation could not run.
    #[must_use]
    pub fn error(
        path: &str,
        format: Option<Format>,
        profile: Option<String>,
        note: String,
    ) -> Self {
        Self {
            path: path.to_string(),
            format,
            profile,
            status: Status::Error,
            diagnostics: Vec::new(),
            note: Some(note),
        }
    }

    #[must_use]
    pub fn count(&self, severity: Severity) -> usize {
        self.diagnostics
            .iter()
            .filter(|diagnostic| diagnostic.severity == severity)
            .count()
    }
}

/// The process exit code for a batch of reports: 2 if any validation
/// could not run, else 1 if any file is nonconformant, else 0.
#[must_use]
pub fn exit_code(reports: &[FileReport]) -> u8 {
    reports
        .iter()
        .map(|report| report.status.exit_code())
        .max()
        .unwrap_or(0)
}

/// The most bytes the SVG probe reads looking for the root element.
const SVG_PROLOG_BYTES: usize = 8192;

/// The DOS EPS binary-wrapper signature.
const DOS_EPS_SIGNATURE: [u8; 4] = [0xC5, 0xD0, 0xD3, 0xC6];

/// Detect a vector format from the leading bytes. `None` means no
/// supported format matched.
#[must_use]
pub fn detect(bytes: &[u8]) -> Option<Format> {
    if bytes.starts_with(b"%PDF-") {
        return Some(Format::Pdf);
    }
    if bytes.starts_with(b"%!PS") || bytes.starts_with(&DOS_EPS_SIGNATURE) {
        return Some(Format::PostScript);
    }
    if matches!(
        eikogram_emf::detect_format(bytes),
        Ok(eikogram_emf::Format::Emf)
    ) {
        return Some(Format::Emf);
    }
    if looks_like_svg(bytes) {
        return Some(Format::Svg);
    }
    if looks_like_cgm(bytes) {
        return Some(Format::Cgm);
    }
    None
}

fn find(haystack: &[u8], needle: &[u8]) -> Option<usize> {
    if needle.is_empty() || haystack.len() < needle.len() {
        return None;
    }
    haystack
        .windows(needle.len())
        .position(|window| window == needle)
}

/// Whether the bounded prolog holds an `<svg` root element (or a
/// prefixed `svg:svg` root) whose start tag declares the SVG namespace.
fn looks_like_svg(bytes: &[u8]) -> bool {
    let end = bytes.len().min(SVG_PROLOG_BYTES);
    let mut prefix = &bytes[..end];
    if let Some(stripped) = prefix.strip_prefix(&[0xEF, 0xBB, 0xBF]) {
        prefix = stripped;
    }
    if !matches!(
        prefix.iter().find(|byte| !byte.is_ascii_whitespace()),
        Some(b'<')
    ) {
        return false;
    }

    let mut offset = 0;
    while let Some(position) = find(&prefix[offset..], b"<svg") {
        let start = offset + position;
        let name_end = if prefix.get(start + 4..start + 8) == Some(b":svg") {
            start + 8
        } else {
            start + 4
        };
        let boundary = matches!(
            prefix.get(name_end),
            Some(b' ' | b'\t' | b'\r' | b'\n' | b'>' | b'/')
        );
        if boundary {
            if let Some(close) = prefix[name_end..].iter().position(|byte| *byte == b'>') {
                let tag = &prefix[start..name_end + close];
                if find(tag, b"http://www.w3.org/2000/svg").is_some() {
                    return true;
                }
            }
        }
        offset = start + 4;
    }
    false
}

/// Whether the bytes start with the clear-text CGM `BEGMF` element.
fn cgm_cleartext(bytes: &[u8]) -> bool {
    bytes
        .iter()
        .position(|byte| !byte.is_ascii_whitespace())
        .is_some_and(|start| bytes[start..].starts_with(b"BEGMF"))
}

/// Whether the leading word is the binary `BEGIN METAFILE` element
/// (class 0, identifier 1).
fn cgm_binary(bytes: &[u8]) -> bool {
    if bytes.len() < 2 {
        return false;
    }
    let word = u16::from_be_bytes([bytes[0], bytes[1]]);
    (word >> 12) == 0 && ((word >> 5) & 0x7F) == 1
}

fn looks_like_cgm(bytes: &[u8]) -> bool {
    cgm_cleartext(bytes) || cgm_binary(bytes)
}

/// Validate one file's bytes, detecting its format from content and
/// running the Rust validator that exists for that format.
#[must_use]
pub fn validate_bytes(path: &str, bytes: &[u8], profile: Option<&str>) -> FileReport {
    let Some(format) = detect(bytes) else {
        return FileReport::error(
            path,
            None,
            profile.map(str::to_string),
            "format not detected (expected SVG, PDF, CGM, EMF or PostScript/EPS bytes)".to_string(),
        );
    };
    match format {
        Format::Pdf => validate_pdf(path, bytes, profile),
        Format::Cgm => validate_cgm(path, bytes, profile),
        Format::Svg | Format::Emf | Format::PostScript => {
            no_validator_report(path, format, bytes, profile)
        }
    }
}

fn validate_pdf(path: &str, bytes: &[u8], profile: Option<&str>) -> FileReport {
    let profile_name = profile.unwrap_or("structural");
    let document = match eikogram_pdf::parse(bytes) {
        Ok(document) => document,
        Err(error) => {
            return FileReport {
                path: path.to_string(),
                format: Some(Format::Pdf),
                profile: Some(profile_name.to_string()),
                status: Status::Nonconformant,
                diagnostics: vec![Diagnostic {
                    code: "pdf.parse".to_string(),
                    severity: Severity::Error,
                    message: error.to_string(),
                    offset: None,
                }],
                note: None,
            };
        }
    };

    let Some(name) = profile else {
        return FileReport {
            path: path.to_string(),
            format: Some(Format::Pdf),
            profile: Some("structural".to_string()),
            status: Status::Conformant,
            diagnostics: Vec::new(),
            note: None,
        };
    };

    let Some(selected) = pdf_profile(name) else {
        return profile_error(path, Format::Pdf, name);
    };
    let diagnostics: Vec<Diagnostic> = eikogram_pdf::conformance::validate(&document, selected)
        .into_iter()
        .map(|diagnostic| Diagnostic {
            code: diagnostic.code.to_string(),
            severity: match diagnostic.severity {
                eikogram_pdf::conformance::Severity::Error => Severity::Error,
                eikogram_pdf::conformance::Severity::Warning => Severity::Warning,
            },
            message: diagnostic.message,
            offset: None,
        })
        .collect();
    let status = if diagnostics
        .iter()
        .any(|diagnostic| diagnostic.severity == Severity::Error)
    {
        Status::Nonconformant
    } else {
        Status::Conformant
    };
    FileReport {
        path: path.to_string(),
        format: Some(Format::Pdf),
        profile: Some(name.to_string()),
        status,
        diagnostics,
        note: None,
    }
}

fn pdf_profile(name: &str) -> Option<eikogram_pdf::conformance::Profile> {
    use eikogram_pdf::conformance::Profile;
    match name {
        "pdfa4" => Some(Profile::PdfA4),
        "pdfua2" => Some(Profile::PdfUA2),
        "wtpdf" => Some(Profile::Wtpdf),
        _ => None,
    }
}

fn validate_cgm(path: &str, bytes: &[u8], profile: Option<&str>) -> FileReport {
    let profile_name = profile.unwrap_or("webcgm21");
    if profile.is_some() && profile_name != "webcgm21" {
        return profile_error(path, Format::Cgm, profile_name);
    }

    let parsed = if cgm_cleartext(bytes) {
        eikogram_cgm::Document::parse_cleartext(bytes).map_err(|error| error.to_string())
    } else {
        eikogram_cgm::Document::parse(bytes).map_err(|error| error.to_string())
    };
    let document = match parsed {
        Ok(document) => document,
        Err(message) => {
            return FileReport {
                path: path.to_string(),
                format: Some(Format::Cgm),
                profile: Some(profile_name.to_string()),
                status: Status::Nonconformant,
                diagnostics: vec![Diagnostic {
                    code: "cgm.parse".to_string(),
                    severity: Severity::Error,
                    message,
                    offset: None,
                }],
                note: None,
            };
        }
    };

    let report = eikogram_cgm::webcgm::validate(&document);
    let diagnostics: Vec<Diagnostic> = report
        .diagnostics()
        .iter()
        .map(|diagnostic| Diagnostic {
            code: format!("{:?}", diagnostic.code),
            severity: match diagnostic.severity {
                eikogram_cgm::webcgm::Severity::Error => Severity::Error,
                eikogram_cgm::webcgm::Severity::Warning => Severity::Warning,
            },
            message: diagnostic.message.clone(),
            offset: Some(diagnostic.offset),
        })
        .collect();
    let status = if report.is_valid() {
        Status::Conformant
    } else {
        Status::Nonconformant
    };
    FileReport {
        path: path.to_string(),
        format: Some(Format::Cgm),
        profile: Some(profile_name.to_string()),
        status,
        diagnostics,
        note: None,
    }
}

fn no_validator_report(
    path: &str,
    format: Format,
    bytes: &[u8],
    profile: Option<&str>,
) -> FileReport {
    if let Some(name) = profile {
        return profile_error(path, format, name);
    }
    let parse = parse_check(format, bytes);
    FileReport {
        path: path.to_string(),
        format: Some(format),
        profile: None,
        status: Status::NoValidator,
        diagnostics: Vec::new(),
        note: Some(format!(
            "no Rust conformance validator for {}; the Ruby gem {} supplies the validation lens \
             (parse check: {})",
            format.name(),
            format.ruby_validator(),
            parse
        )),
    }
}

fn parse_check(format: Format, bytes: &[u8]) -> String {
    match format {
        Format::Svg => {
            let text = String::from_utf8_lossy(bytes);
            if let Err(error) = eikogram_svg::input_policy::validate(&text) {
                return format!("failed: {error}");
            }
            match eikogram_svg::decode(&text) {
                Ok(_) => "ok".to_string(),
                Err(error) => format!("failed: {error}"),
            }
        }
        Format::Emf => match eikogram_emf::parse(bytes, &eikogram_emf::ParseLimits::default()) {
            Ok(document) => format!("ok, {} parse diagnostic(s)", document.diagnostics().len()),
            Err(error) => format!("failed: {error}"),
        },
        Format::PostScript => {
            let source = String::from_utf8_lossy(bytes);
            match eikogram_postscript::Document::parse(&source) {
                Ok(document) => format!("ok, {} page(s)", document.pages.len()),
                Err(error) => format!("failed: {error}"),
            }
        }
        Format::Pdf | Format::Cgm => "not applicable".to_string(),
    }
}

fn profile_error(path: &str, format: Format, name: &str) -> FileReport {
    let known = known_profiles(format);
    let known = if known.is_empty() {
        format!(
            "the Rust {} crate has no conformance validator for {} and therefore no profiles \
             (the Ruby gem {} supplies the validation lens)",
            format.rust_crate(),
            format.name(),
            format.ruby_validator()
        )
    } else {
        format!("known profiles: {known}")
    };
    FileReport::error(
        path,
        Some(format),
        Some(name.to_string()),
        format!("unknown profile `{name}` for {}: {known}", format.name()),
    )
}

fn known_profiles(format: Format) -> String {
    let names: Vec<&str> = PROFILES
        .iter()
        .filter(|profile| profile.format == format)
        .map(|profile| profile.name)
        .collect();
    names.join(", ")
}

/// Render the human-readable report for `eikogram validate`.
#[must_use]
pub fn render_validate_text(reports: &[FileReport]) -> String {
    let mut out = String::new();
    for report in reports {
        let format = report.format.map(Format::name).unwrap_or("unknown");
        let profile = report
            .profile
            .as_deref()
            .map(|name| format!(" [{name}]"))
            .unwrap_or_default();
        let errors = report.count(Severity::Error);
        let warnings = report.count(Severity::Warning);
        let verdict = match report.status {
            Status::Conformant => format!("conformant ({errors} errors, {warnings} warnings)"),
            Status::Nonconformant => {
                format!("nonconformant ({errors} errors, {warnings} warnings)")
            }
            Status::NoValidator => "no_validator".to_string(),
            Status::Error => "error".to_string(),
        };
        let _ = writeln!(out, "{}: {format}{profile}: {verdict}", report.path);
        if let Some(note) = &report.note {
            let _ = writeln!(out, "  note: {note}");
        }
        for diagnostic in &report.diagnostics {
            match diagnostic.offset {
                Some(offset) => {
                    let _ = writeln!(
                        out,
                        "  {} [{}] at byte {offset}: {}",
                        diagnostic.severity.name(),
                        diagnostic.code,
                        diagnostic.message
                    );
                }
                None => {
                    let _ = writeln!(
                        out,
                        "  {} [{}]: {}",
                        diagnostic.severity.name(),
                        diagnostic.code,
                        diagnostic.message
                    );
                }
            }
        }
    }
    out
}

/// Render the `--json` report for `eikogram validate`.
#[must_use]
pub fn render_validate_json(reports: &[FileReport]) -> String {
    let files: Vec<serde_json::Value> = reports
        .iter()
        .map(|report| {
            let diagnostics: Vec<serde_json::Value> = report
                .diagnostics
                .iter()
                .map(|diagnostic| {
                    serde_json::json!({
                        "severity": diagnostic.severity.name(),
                        "code": diagnostic.code,
                        "message": diagnostic.message,
                        "offset": diagnostic.offset,
                    })
                })
                .collect();
            serde_json::json!({
                "path": report.path,
                "format": report.format.map(Format::name),
                "profile": report.profile,
                "status": report.status.name(),
                "errors": report.count(Severity::Error),
                "warnings": report.count(Severity::Warning),
                "note": report.note,
                "diagnostics": diagnostics,
            })
        })
        .collect();
    let payload = serde_json::json!({
        "tool": "eikogram",
        "version": env!("CARGO_PKG_VERSION"),
        "files": files,
        "exit_code": exit_code(reports),
    });
    serde_json::to_string_pretty(&payload).unwrap_or_else(|_| "{}".to_string())
}

/// Render the human-readable `eikogram formats` table.
#[must_use]
pub fn render_formats_text() -> String {
    let mut out = String::new();
    let _ = writeln!(
        out,
        "{:<12}{:<14}{:<28}{:<28}RUBY VALIDATOR",
        "FORMAT", "EXTENSIONS", "RUST VALIDATOR", "PROFILES"
    );
    for format in Format::ALL {
        let extensions = format.extensions().join(", ");
        let validator = format.rust_validator().unwrap_or("-");
        let profiles = known_profiles(format);
        let profiles = if profiles.is_empty() {
            "-".to_string()
        } else {
            profiles
        };
        let _ = writeln!(
            out,
            "{:<12}{:<14}{:<28}{:<28}{}",
            format.name(),
            extensions,
            validator,
            profiles,
            format.ruby_validator()
        );
    }
    out
}

/// Render the `--json` `eikogram formats` payload.
#[must_use]
pub fn render_formats_json() -> String {
    let formats: Vec<serde_json::Value> = Format::ALL
        .iter()
        .map(|format| {
            let profiles: Vec<&str> = PROFILES
                .iter()
                .filter(|profile| profile.format == *format)
                .map(|profile| profile.name)
                .collect();
            serde_json::json!({
                "format": format.name(),
                "extensions": format.extensions(),
                "rust_validator": format.rust_validator(),
                "profiles": profiles,
                "ruby_validator": format.ruby_validator(),
            })
        })
        .collect();
    serde_json::to_string_pretty(&serde_json::json!({
        "tool": "eikogram",
        "version": env!("CARGO_PKG_VERSION"),
        "formats": formats,
    }))
    .unwrap_or_else(|_| "{}".to_string())
}

/// Render the human-readable `eikogram profiles` table.
#[must_use]
pub fn render_profiles_text() -> String {
    let mut out = String::new();
    let _ = writeln!(out, "{:<12}{:<12}DESCRIPTION", "FORMAT", "PROFILE");
    for profile in PROFILES {
        let _ = writeln!(
            out,
            "{:<12}{:<12}{}",
            profile.format.name(),
            profile.name,
            profile.description
        );
    }
    out
}

/// Render the `--json` `eikogram profiles` payload.
#[must_use]
pub fn render_profiles_json() -> String {
    let profiles: Vec<serde_json::Value> = PROFILES
        .iter()
        .map(|profile| {
            serde_json::json!({
                "format": profile.format.name(),
                "name": profile.name,
                "description": profile.description,
            })
        })
        .collect();
    serde_json::to_string_pretty(&serde_json::json!({
        "tool": "eikogram",
        "version": env!("CARGO_PKG_VERSION"),
        "profiles": profiles,
    }))
    .unwrap_or_else(|_| "{}".to_string())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn detects_pdf_from_its_signature() {
        assert_eq!(detect(b"%PDF-2.0\n"), Some(Format::Pdf));
    }

    #[test]
    fn detects_postscript_and_dos_eps() {
        assert_eq!(detect(b"%!PS-Adobe-3.0\n"), Some(Format::PostScript));
        assert_eq!(
            detect(&[0xC5, 0xD0, 0xD3, 0xC6, 0, 0, 0, 0]),
            Some(Format::PostScript)
        );
    }

    #[test]
    fn detects_emf_from_record_type_and_magic() {
        let mut bytes = vec![0u8; 48];
        bytes[..4].copy_from_slice(&1u32.to_le_bytes());
        bytes[0x28..0x2C].copy_from_slice(&0x464D_4520u32.to_le_bytes());
        assert_eq!(detect(&bytes), Some(Format::Emf));
    }

    #[test]
    fn detects_svg_by_root_and_namespace() {
        assert_eq!(
            detect(b"<?xml version=\"1.0\"?>\n<svg xmlns=\"http://www.w3.org/2000/svg\"/>"),
            Some(Format::Svg)
        );
        assert_eq!(
            detect(b"<svg:svg xmlns:svg=\"http://www.w3.org/2000/svg\"></svg:svg>"),
            Some(Format::Svg)
        );
        assert_eq!(detect(b"<svg xmlns=\"http://example.com/other\"/>"), None);
        assert_eq!(detect(b"not markup at all"), None);
    }

    #[test]
    fn detects_cgm_binary_and_clear_text() {
        // BEGIN METAFILE short form: class 0, identifier 1, length 11.
        let mut binary = vec![0x00, 0x2B];
        binary.extend_from_slice(b"\x0bwebcgm");
        binary.push(0);
        assert_eq!(detect(&binary), Some(Format::Cgm));
        assert_eq!(detect(b"BEGMF 'p'; ENDMF;"), Some(Format::Cgm));
        assert_eq!(detect(b"  \nBEGMF 'p';"), Some(Format::Cgm));
    }

    #[test]
    fn unknown_bytes_are_not_detected() {
        assert_eq!(detect(b""), None);
        assert_eq!(detect(b"\x89PNG\r\n\x1a\n"), None);
    }

    #[test]
    fn exit_code_is_the_worst_status() {
        let ok = FileReport {
            path: "a".into(),
            format: Some(Format::Pdf),
            profile: Some("structural".into()),
            status: Status::Conformant,
            diagnostics: Vec::new(),
            note: None,
        };
        let bad = FileReport {
            status: Status::Nonconformant,
            ..ok.clone()
        };
        let broken = FileReport {
            status: Status::Error,
            ..ok.clone()
        };
        assert_eq!(exit_code(std::slice::from_ref(&ok)), 0);
        assert_eq!(exit_code(&[ok, bad.clone()]), 1);
        assert_eq!(exit_code(&[bad, broken]), 2);
    }

    #[test]
    fn profile_lookup_is_scoped_to_the_format() {
        assert!(profile_for(Format::Pdf, "pdfa4").is_some());
        assert!(profile_for(Format::Pdf, "webcgm21").is_none());
        assert!(profile_for(Format::Cgm, "webcgm21").is_some());
        assert!(profile_for(Format::Svg, "base").is_none());
    }

    #[test]
    fn formats_and_profiles_render_their_known_names() {
        let formats = render_formats_text();
        for name in ["svg", "pdf", "cgm", "emf", "postscript"] {
            assert!(formats.contains(name), "{formats}");
        }
        let profiles = render_profiles_text();
        for name in ["pdfa4", "pdfua2", "wtpdf", "webcgm21"] {
            assert!(profiles.contains(name), "{profiles}");
        }
    }
}
