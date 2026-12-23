//! End-to-end tests of the `eikogram` binary: argument handling, format
//! detection from content, per-format validation, JSON output, and the
//! documented exit codes (0 conformant, 1 nonconformant, 2 error).

use std::path::PathBuf;
use std::process::{Command, Output};

use eikogram_pdf::model::{Document, Object, Value};
use eikogram_pdf::writer::{self, Conformance, PdfA4Level};

const BIN: &str = env!("CARGO_BIN_EXE_eikogram");

/// A temp file fixture removed when the test ends.
struct Fixture {
    path: PathBuf,
}

impl Fixture {
    fn new(name: &str, bytes: &[u8]) -> Self {
        use std::sync::atomic::{AtomicUsize, Ordering};
        static SEQUENCE: AtomicUsize = AtomicUsize::new(0);
        let unique = SEQUENCE.fetch_add(1, Ordering::Relaxed);
        let dir = std::env::temp_dir().join(format!("eikogram-cli-test-{}", std::process::id()));
        std::fs::create_dir_all(&dir).expect("temp dir is writable");
        let path = dir.join(format!("{unique}-{name}"));
        std::fs::write(&path, bytes).expect("fixture is writable");
        Self { path }
    }

    fn arg(&self) -> String {
        self.path.to_string_lossy().into_owned()
    }
}

impl Drop for Fixture {
    fn drop(&mut self) {
        let _ = std::fs::remove_file(&self.path);
    }
}

fn run(args: &[&str]) -> Output {
    Command::new(BIN)
        .args(args)
        .output()
        .expect("eikogram runs")
}

fn stdout(output: &Output) -> String {
    String::from_utf8_lossy(&output.stdout).into_owned()
}

fn stderr(output: &Output) -> String {
    String::from_utf8_lossy(&output.stderr).into_owned()
}

// ---- SVG ---------------------------------------------------------------

const SVG: &[u8] =
    b"<svg xmlns=\"http://www.w3.org/2000/svg\"><rect width=\"1\" height=\"1\"/></svg>";

#[test]
fn svg_is_detected_but_reports_no_validator_and_exits_2() {
    let file = Fixture::new("valid.svg", SVG);
    let output = run(&["validate", &file.arg()]);
    assert_eq!(output.status.code(), Some(2));
    let text = stdout(&output);
    assert!(text.contains("svg: no_validator"), "{text}");
    assert!(
        text.contains("no Rust conformance validator for svg"),
        "{text}"
    );
    assert!(text.contains("parse check: ok"), "{text}");
    assert!(!text.contains("conformant"), "{text}");
}

#[test]
fn malformed_svg_reports_parse_failed_and_still_no_validator() {
    let file = Fixture::new(
        "broken.svg",
        b"<svg xmlns=\"http://www.w3.org/2000/svg\"><g></svg>",
    );
    let output = run(&["validate", &file.arg()]);
    assert_eq!(output.status.code(), Some(2));
    let text = stdout(&output);
    assert!(text.contains("no_validator"), "{text}");
    assert!(text.contains("parse check: failed"), "{text}");
}

#[test]
fn svg_profile_is_an_error_because_rust_has_no_svg_profiles() {
    let file = Fixture::new("profiled.svg", SVG);
    let output = run(&["validate", "--profile", "base", &file.arg()]);
    assert_eq!(output.status.code(), Some(2));
    let text = stdout(&output);
    assert!(text.contains("unknown profile `base` for svg"), "{text}");
    assert!(text.contains("no conformance validator for svg"), "{text}");
}

// ---- CGM ---------------------------------------------------------------

fn short(class: u8, id: u8, params: &[u8]) -> Vec<u8> {
    if params.len() > 30 {
        let header = ((u16::from(class)) << 12) | ((u16::from(id) & 0x7F) << 5) | 31u16;
        let mut out = header.to_be_bytes().to_vec();
        let chunks: Vec<&[u8]> = params.chunks(0x7FFF).collect();
        for (index, chunk) in chunks.iter().enumerate() {
            let mut word = chunk.len() as u16 & 0x7FFF;
            if index + 1 < chunks.len() {
                word |= 0x8000;
            }
            out.extend_from_slice(&word.to_be_bytes());
            out.extend_from_slice(chunk);
            if chunk.len() % 2 == 1 {
                out.push(0);
            }
        }
        return out;
    }
    let header = ((u16::from(class)) << 12) | ((u16::from(id) & 0x7F) << 5) | params.len() as u16;
    let mut out = header.to_be_bytes().to_vec();
    out.extend_from_slice(params);
    if params.len() % 2 == 1 {
        out.push(0);
    }
    out
}

fn cat(parts: &[Vec<u8>]) -> Vec<u8> {
    parts.iter().flatten().copied().collect()
}

fn i16s(values: &[i64]) -> Vec<u8> {
    values
        .iter()
        .flat_map(|value| (*value as i16).to_be_bytes())
        .collect()
}

fn string(value: &str) -> Vec<u8> {
    let mut out = vec![value.len() as u8];
    out.extend_from_slice(value.as_bytes());
    out
}

fn fixed16_16(value: f64) -> Vec<u8> {
    ((value * 65536.0).round() as i32).to_be_bytes().to_vec()
}

fn webcgm_prefix(description: &str) -> Vec<u8> {
    cat(&[
        short(0, 1, &string("webcgm")),
        short(1, 1, &i16s(&[1])),
        short(1, 2, &string(description)),
        short(1, 15, &string("DRAWINGPLUS")),
        short(1, 12, &i16s(&[1])),
        short(0, 3, &string("P")),
        short(2, 1, &cat(&[i16s(&[1]), fixed16_16(1.0)])),
        short(2, 6, &i16s(&[0, 0, 100, 100])),
        short(0, 4, &[]),
    ])
}

fn webcgm_suffix() -> Vec<u8> {
    cat(&[short(0, 5, &[]), short(0, 2, &[])])
}

fn valid_webcgm() -> Vec<u8> {
    cat(&[
        webcgm_prefix("ProfileId:WebCGM ProfileEd:2.1 ColourClass:colour"),
        short(2, 2, &i16s(&[1])),
        short(5, 4, &[255, 0, 0]),
        short(4, 1, &i16s(&[1, 1, 10, 10])),
        webcgm_suffix(),
    ])
}

#[test]
fn conforming_webcgm_exits_0() {
    let file = Fixture::new("valid.cgm", &valid_webcgm());
    let output = run(&["validate", &file.arg()]);
    assert_eq!(output.status.code(), Some(0));
    let text = stdout(&output);
    assert!(text.contains("cgm [webcgm21]: conformant"), "{text}");
}

#[test]
fn nonconforming_webcgm_exits_1_with_diagnostic() {
    let bytes = cat(&[
        webcgm_prefix("ProfileEd:2.1 ColourClass:colour"),
        short(2, 2, &i16s(&[1])),
        short(5, 4, &[255, 0, 0]),
        short(4, 1, &i16s(&[1, 1, 10, 10])),
        webcgm_suffix(),
    ]);
    let file = Fixture::new("no-profile-id.cgm", &bytes);
    let output = run(&["validate", &file.arg()]);
    assert_eq!(output.status.code(), Some(1));
    let text = stdout(&output);
    assert!(text.contains("nonconformant"), "{text}");
    assert!(text.contains("MissingProfileId"), "{text}");
}

#[test]
fn unknown_cgm_profile_exits_2() {
    let file = Fixture::new("profiled.cgm", &valid_webcgm());
    let output = run(&["validate", "--profile", "webcgm20", &file.arg()]);
    assert_eq!(output.status.code(), Some(2));
    assert!(stdout(&output).contains("unknown profile `webcgm20` for cgm"));
}

// ---- PDF ---------------------------------------------------------------

fn minimal_pdf_document() -> Document {
    let mut document = Document {
        version: Some("1.7".to_string()),
        ..Document::default()
    };
    document.insert(Object::indirect(
        Value::Dictionary(vec![
            (Value::name(b"Type"), Value::name(b"Catalog")),
            (Value::name(b"Pages"), Value::Reference { oid: 2, gen: 0 }),
        ]),
        1,
        0,
    ));
    document.insert(Object::indirect(
        Value::Dictionary(vec![
            (Value::name(b"Type"), Value::name(b"Pages")),
            (
                Value::name(b"Kids"),
                Value::Array(vec![Value::Reference { oid: 3, gen: 0 }]),
            ),
            (Value::name(b"Count"), Value::Integer(1)),
        ]),
        2,
        0,
    ));
    document.insert(Object::indirect(
        Value::Dictionary(vec![
            (Value::name(b"Type"), Value::name(b"Page")),
            (Value::name(b"Parent"), Value::Reference { oid: 2, gen: 0 }),
            (
                Value::name(b"MediaBox"),
                Value::Array(vec![
                    Value::Integer(0),
                    Value::Integer(0),
                    Value::Integer(612),
                    Value::Integer(792),
                ]),
            ),
            (Value::name(b"Resources"), Value::Dictionary(vec![])),
        ]),
        3,
        0,
    ));
    document.trailer = Some(Value::Dictionary(vec![(
        Value::name(b"Root"),
        Value::Reference { oid: 1, gen: 0 },
    )]));
    document
}

fn plain_pdf() -> Vec<u8> {
    eikogram_pdf::to_bytes(&minimal_pdf_document())
}

fn conforming_pdfa4() -> Vec<u8> {
    writer::write_conforming(
        &minimal_pdf_document(),
        Conformance {
            pdfa4: Some(PdfA4Level::Basic),
            ..Conformance::default()
        },
    )
    .expect("write_conforming succeeds")
}

#[test]
fn pdf_structural_check_is_the_default_lens_and_exits_0() {
    let file = Fixture::new("plain.pdf", &plain_pdf());
    let output = run(&["validate", &file.arg()]);
    assert_eq!(output.status.code(), Some(0));
    assert!(stdout(&output).contains("pdf [structural]: conformant"));
}

#[test]
fn pdf_conformance_profile_reports_diagnostics_and_exits_1() {
    let file = Fixture::new("plain.pdf", &plain_pdf());
    let output = run(&["validate", "--profile", "pdfa4", &file.arg()]);
    assert_eq!(output.status.code(), Some(1));
    let text = stdout(&output);
    assert!(text.contains("pdf [pdfa4]: nonconformant"), "{text}");
    assert!(text.contains("PDFA4-001"), "{text}");
}

#[test]
fn conforming_pdfa4_passes_pdfa4_and_fails_another_profile() {
    let file = Fixture::new("conforming-a4.pdf", &conforming_pdfa4());
    let ok = run(&["validate", "--profile", "pdfa4", &file.arg()]);
    assert_eq!(ok.status.code(), Some(0), "{}", stdout(&ok));
    let other = run(&["validate", "--profile", "pdfua2", &file.arg()]);
    assert_eq!(other.status.code(), Some(1), "{}", stdout(&other));
    assert!(stdout(&other).contains("PDFUA2-002"));
}

#[test]
fn pdf_diagnostics_and_exit_code_render_as_json() {
    let file = Fixture::new("plain.json.pdf", &plain_pdf());
    let output = run(&["validate", "--profile", "pdfa4", "--json", &file.arg()]);
    assert_eq!(output.status.code(), Some(1));
    let value: serde_json::Value = serde_json::from_str(&stdout(&output)).expect("valid json");
    assert_eq!(value["tool"], "eikogram");
    assert_eq!(value["exit_code"], 1);
    let report = &value["files"][0];
    assert_eq!(report["format"], "pdf");
    assert_eq!(report["profile"], "pdfa4");
    assert_eq!(report["status"], "nonconformant");
    let codes: Vec<&str> = report["diagnostics"]
        .as_array()
        .expect("diagnostics array")
        .iter()
        .filter_map(|diagnostic| diagnostic["code"].as_str())
        .collect();
    assert!(codes.contains(&"PDFA4-001"), "{codes:?}");
}

#[test]
fn unknown_pdf_profile_exits_2() {
    let file = Fixture::new("unknown-profile.pdf", &plain_pdf());
    let output = run(&["validate", "--profile", "pdfx", &file.arg()]);
    assert_eq!(output.status.code(), Some(2));
    let text = stdout(&output);
    assert!(text.contains("unknown profile `pdfx` for pdf"), "{text}");
    assert!(text.contains("pdfa4, pdfua2, wtpdf"), "{text}");
}

#[test]
fn broken_pdf_is_nonconformant_with_a_parse_diagnostic() {
    let file = Fixture::new("broken.pdf", b"%PDF-2.0\nnot an object at all");
    let output = run(&["validate", &file.arg()]);
    assert_eq!(output.status.code(), Some(1));
    let text = stdout(&output);
    assert!(text.contains("nonconformant"), "{text}");
    assert!(text.contains("pdf.parse"), "{text}");
}

// ---- EMF and PostScript (no Rust validator) ----------------------------

#[test]
fn emf_is_detected_and_reports_no_validator() {
    let mut bytes = vec![0u8; 48];
    bytes[..4].copy_from_slice(&1u32.to_le_bytes());
    bytes[0x28..0x2C].copy_from_slice(&0x464D_4520u32.to_le_bytes());
    let file = Fixture::new("header.emf", &bytes);
    let output = run(&["validate", &file.arg()]);
    assert_eq!(output.status.code(), Some(2));
    let text = stdout(&output);
    assert!(text.contains("emf: no_validator"), "{text}");
    assert!(
        text.contains("no Rust conformance validator for emf"),
        "{text}"
    );
    assert!(text.contains("parse check: failed"), "{text}");
}

#[test]
fn postscript_is_detected_and_reports_no_validator() {
    let file = Fixture::new(
        "poster.ps",
        b"%!PS-Adobe-3.0\n%%Title: t\nnewpath 0 0 moveto 1 1 lineto stroke showpage\n",
    );
    let output = run(&["validate", &file.arg()]);
    assert_eq!(output.status.code(), Some(2));
    let text = stdout(&output);
    assert!(text.contains("postscript: no_validator"), "{text}");
    assert!(text.contains("parse check: ok"), "{text}");
}

// ---- errors, info verbs ------------------------------------------------

#[test]
fn unknown_format_and_missing_files_exit_2() {
    let unknown = Fixture::new("blob.bin", b"\x89PNG\r\n\x1a\nrest");
    let output = run(&["validate", &unknown.arg()]);
    assert_eq!(output.status.code(), Some(2));
    assert!(stdout(&output).contains("format not detected"));

    let missing = run(&["validate", "/nonexistent/eikogram-cli-absent.file"]);
    assert_eq!(missing.status.code(), Some(2));
    assert!(stdout(&missing).contains("cannot read file"));
}

#[test]
fn usage_errors_exit_2() {
    assert_eq!(run(&[]).status.code(), Some(2));
    assert_eq!(run(&["validate"]).status.code(), Some(2));
    assert_eq!(run(&["frobnicate"]).status.code(), Some(2));
    assert_eq!(run(&["validate", "--bogus"]).status.code(), Some(2));
}

#[test]
fn multiple_files_use_the_worst_exit_code() {
    let ok = Fixture::new("multi-ok.cgm", &valid_webcgm());
    let bad = Fixture::new("multi-bad.svg", SVG);
    let output = run(&["validate", &ok.arg(), &bad.arg()]);
    assert_eq!(output.status.code(), Some(2));
    let text = stdout(&output);
    assert!(text.contains("conformant"), "{text}");
    assert!(text.contains("no_validator"), "{text}");
}

#[test]
fn version_prints_the_crate_version() {
    let output = run(&["--version"]);
    assert_eq!(output.status.code(), Some(0));
    assert!(stdout(&output).starts_with("eikogram 0.1.0"));
}

#[test]
fn formats_lists_every_format_with_its_validator_and_profiles() {
    let output = run(&["formats"]);
    assert_eq!(output.status.code(), Some(0));
    let text = stdout(&output);
    for needle in [
        "svg",
        "pdf",
        "cgm",
        "emf",
        "postscript",
        "eikogram-pdf conformance",
        "eikogram-cgm webcgm",
        "pdfa4, pdfua2, wtpdf",
        "eikogram-svg-conform",
    ] {
        assert!(text.contains(needle), "missing {needle} in:\n{text}");
    }

    let json = run(&["formats", "--json"]);
    let value: serde_json::Value = serde_json::from_str(&stdout(&json)).expect("json");
    assert_eq!(value["formats"].as_array().expect("formats array").len(), 5);
}

#[test]
fn profiles_lists_the_rust_profiles() {
    let output = run(&["profiles"]);
    assert_eq!(output.status.code(), Some(0));
    let text = stdout(&output);
    for needle in ["pdfa4", "pdfua2", "wtpdf", "webcgm21"] {
        assert!(text.contains(needle), "{text}");
    }

    let json = run(&["profiles", "--json"]);
    let value: serde_json::Value = serde_json::from_str(&stdout(&json)).expect("json");
    assert_eq!(
        value["profiles"].as_array().expect("profiles array").len(),
        4
    );
}

#[test]
fn help_prints_usage_and_exit_codes() {
    let output = run(&["--help"]);
    assert_eq!(output.status.code(), Some(0));
    let text = stdout(&output);
    assert!(text.contains("eikogram validate FILE..."), "{text}");
    assert!(text.contains("EXIT CODES"), "{text}");
    assert!(stderr(&output).is_empty());
}
