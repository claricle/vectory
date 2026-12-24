//! The hub family — the C ABI over the claricle hub conversion
//! (`claricle::convert`).
//!
//! The Ruby gem's native conversion lane (claricle/claricle#146): every
//! conversion the hub implements, over the same conversion entry point the
//! hub crate publishes.
//!
//! ## The ABI
//!
//! ```c
//! typedef struct ClaricleBuf { uint8_t *ptr; size_t len; } ClaricleBuf;
//! int32_t claricle_v1_abi_version(void);
//! int32_t claricle_v1_convert(const uint8_t *input, size_t input_len,
//!                             int32_t from, int32_t to,
//!                             ClaricleBuf *out_bytes, ClaricleBuf *out_meta);
//! int32_t claricle_v1_formats(ClaricleBuf *out);
//! int32_t claricle_v1_matrix(ClaricleBuf *out);
//! void    claricle_v1_free(ClaricleBuf *out);
//! ```
//!
//! ## Format codes
//!
//! The wire codes are the source format names in this order — the order
//! [`claricle_v1_formats`] lists them:
//!
//! | code | format |
//! |------|--------|
//! | 0    | `svg`  |
//! | 1    | `emf`  |
//! | 2    | `cgm`  |
//! | 3    | `pdf`  |
//! | 4    | `ps`   |
//! | 5    | `png`  |
//! | 6    | `dib`  |
//! | 7    | `qr`   |
//!
//! [`claricle_v1_formats`] answers the same names as a JSON array in code
//! order, so the Ruby loader derives its code table from the library
//! rather than transcribing this table.
//!
//! ## Statuses
//!
//! | code | meaning          | error-body `class`    |
//! |------|------------------|-----------------------|
//! | 0    | success          | —                     |
//! | 1    | invalid argument | `ArgumentError`       |
//! | 2    | unsupported pair | `UnsupportedConversion` |
//! | 3    | decode failure   | `DecodeError`         |
//! | 4    | projection loss  | `ProjectionError`     |
//! | 5    | serialize fail   | `SerializeError`      |
//!
//! * status 0 — `out_bytes` holds the converted bytes; `out_meta` holds a
//!   JSON body `{"loss": [{"code": ..., "detail": ...}]}` (an empty array
//!   when the conversion was faithful).
//! * status nonzero — `out_bytes` is the zeroed buffer; `out_meta` holds a
//!   JSON error body `{"class": ..., "message": ...}`. A
//!   [`claricle::Error::Projection`] body additionally carries the
//!   `"loss"` array of the refused projection's entries, and decode and
//!   serialize bodies carry `"format"` and `"detail"`.
//! * the native side owns both buffers until `claricle_v1_free`; Ruby
//!   copies them out first and always frees (the svgpng ownership
//!   discipline). `claricle_v1_free` is the same release for every
//!   `ClaricleBuf` this family writes, success or error.

use std::slice;

use claricle::{Format, LossReport};

/// Statuses the ABI answers with. Distinct from the JSON error body so the
/// loader can raise named Ruby classes without string-matching.
const STATUS_OK: i32 = 0;
const STATUS_INVALID_ARGUMENT: i32 = 1;
const STATUS_UNSUPPORTED: i32 = 2;
const STATUS_DECODE: i32 = 3;
const STATUS_PROJECTION: i32 = 4;
const STATUS_SERIALIZE: i32 = 5;

/// The loader checks this before any call.
const ABI_VERSION: i32 = 1;

/// The format table, in wire-code order. Keep in step with the module
/// documentation and [`claricle_v1_formats`].
const FORMATS: [Format; 8] = [
    Format::Svg,
    Format::Emf,
    Format::Cgm,
    Format::Pdf,
    Format::Ps,
    Format::Png,
    Format::Dib,
    Format::Qr,
];

/// The caller-allocated result buffer (svgpng's ownership shape).
#[repr(C)]
pub struct ClaricleBuf {
    ptr: *mut u8,
    len: usize,
}

impl ClaricleBuf {
    const EMPTY: ClaricleBuf = ClaricleBuf {
        ptr: std::ptr::null_mut(),
        len: 0,
    };
}

/// The ABI version the loader verifies before its first call.
#[no_mangle]
pub extern "C" fn claricle_v1_abi_version() -> i32 {
    ABI_VERSION
}

/// Converts `input` from the format at wire code `from` to the format at
/// wire code `to`, handing back the converted bytes and the loss report.
///
/// # Safety
///
/// `input` must point to `input_len` readable bytes (a null pointer with a
/// zero length reads as the empty input, which fails downstream decoding
/// loudly); `out_bytes` and `out_meta` must each point to a writable
/// `ClaricleBuf` or be null. The results live until `claricle_v1_free`.
#[no_mangle]
pub unsafe extern "C" fn claricle_v1_convert(
    input: *const u8,
    input_len: usize,
    from: i32,
    to: i32,
    out_bytes: *mut ClaricleBuf,
    out_meta: *mut ClaricleBuf,
) -> i32 {
    let Some(bytes) = read_input(input, input_len) else {
        return write_invalid_argument(out_bytes, out_meta, "input is not readable");
    };
    let Some(from_format) = format_from_code(from) else {
        return write_invalid_argument(
            out_bytes,
            out_meta,
            &format!("unknown source format code {from}"),
        );
    };
    let Some(to_format) = format_from_code(to) else {
        return write_invalid_argument(
            out_bytes,
            out_meta,
            &format!("unknown target format code {to}"),
        );
    };
    respond(
        claricle::convert(bytes, from_format, to_format),
        out_bytes,
        out_meta,
    )
}

/// Lists the format names as a JSON array in wire-code order.
///
/// # Safety
///
/// `out` must point to a writable `ClaricleBuf` or be null. The result
/// lives until `claricle_v1_free`.
#[no_mangle]
pub unsafe extern "C" fn claricle_v1_formats(out: *mut ClaricleBuf) -> i32 {
    let names: Vec<&'static str> = FORMATS.iter().map(|format| format.name()).collect();
    match serde_json::to_vec(&names) {
        Ok(body) => write_bytes(out, body, STATUS_OK),
        Err(error) => write_invalid_argument(
            std::ptr::null_mut(),
            out,
            &format!("cannot serialize the format list: {error}"),
        ),
    }
}

/// Lists the supported conversion matrix as a JSON object mapping each
/// source format name to the array of target names it converts to, in
/// wire-code order.
///
/// # Safety
///
/// `out` must point to a writable `ClaricleBuf` or be null. The result
/// lives until `claricle_v1_free`.
#[no_mangle]
pub unsafe extern "C" fn claricle_v1_matrix(out: *mut ClaricleBuf) -> i32 {
    let mut matrix = serde_json::Map::new();
    for from in FORMATS {
        let targets: Vec<&'static str> = FORMATS
            .iter()
            .filter(|&&to| claricle::supports(from, to))
            .map(|format| format.name())
            .collect();
        matrix.insert(from.name().to_string(), serde_json::json!(targets));
    }
    match serde_json::to_vec(&matrix) {
        Ok(body) => write_bytes(out, body, STATUS_OK),
        Err(error) => write_invalid_argument(
            std::ptr::null_mut(),
            out,
            &format!("cannot serialize the conversion matrix: {error}"),
        ),
    }
}

/// Release a buffer this library wrote into `out`. Safe to call with the
/// zeroed buffer Ruby starts from (null pointer, zero length).
///
/// # Safety
///
/// `out` must have been written by this library or zeroed; no concurrent use.
#[no_mangle]
pub unsafe extern "C" fn claricle_v1_free(out: *mut ClaricleBuf) {
    if out.is_null() {
        return;
    }
    let buf = std::ptr::read(out);
    if buf.ptr.is_null() || buf.len == 0 {
        return;
    }
    drop(Vec::from_raw_parts(buf.ptr, buf.len, buf.len));
    std::ptr::write(out, ClaricleBuf::EMPTY);
}

fn format_from_code(code: i32) -> Option<Format> {
    usize::try_from(code)
        .ok()
        .and_then(|index| FORMATS.get(index))
        .copied()
}

/// Views the caller's bytes. Every hub input may be binary (EMF, CGM, PNG,
/// DIB, PDF, QR), so there is no UTF-8 gate here — the hub's decoders
/// decide what a source format accepts.
///
/// # Safety
///
/// `input` must point to `len` readable bytes or be null with `len == 0`.
unsafe fn read_input<'a>(input: *const u8, len: usize) -> Option<&'a [u8]> {
    if input.is_null() {
        return if len == 0 { Some(&[]) } else { None };
    }
    Some(slice::from_raw_parts(input, len))
}

/// The loss report's entries as a JSON array, the one shape every body
/// (success meta and projection error) carries them in.
fn loss_entries(loss: &LossReport) -> serde_json::Value {
    serde_json::json!(loss
        .entries()
        .iter()
        .map(|entry| serde_json::json!({ "code": entry.code, "detail": entry.detail }))
        .collect::<Vec<_>>())
}

/// Writes the success pair or the error body; never panics across the ABI.
fn respond(
    result: Result<(Vec<u8>, LossReport), claricle::Error>,
    out_bytes: *mut ClaricleBuf,
    out_meta: *mut ClaricleBuf,
) -> i32 {
    match result {
        Ok((bytes, loss)) => {
            let meta = serde_json::json!({ "loss": loss_entries(&loss) });
            write_bytes(out_meta, meta.to_string().into_bytes(), STATUS_OK);
            write_bytes(out_bytes, bytes, STATUS_OK)
        }
        Err(error) => {
            let (status, body) = error_body(&error);
            write_bytes(out_bytes, Vec::new(), status);
            write_bytes(out_meta, body.to_string().into_bytes(), status)
        }
    }
}

fn error_body(error: &claricle::Error) -> (i32, serde_json::Value) {
    match error {
        claricle::Error::Unsupported { from, to } => (
            STATUS_UNSUPPORTED,
            serde_json::json!({
                "class": "UnsupportedConversion",
                "message": error.to_string(),
                "from": from.name(),
                "to": to.name(),
            }),
        ),
        claricle::Error::Decode { format, detail } => (
            STATUS_DECODE,
            serde_json::json!({
                "class": "DecodeError",
                "message": error.to_string(),
                "format": format.name(),
                "detail": detail,
            }),
        ),
        claricle::Error::Projection { loss } => (
            STATUS_PROJECTION,
            serde_json::json!({
                "class": "ProjectionError",
                "message": error.to_string(),
                "loss": loss_entries(loss),
            }),
        ),
        claricle::Error::Serialize { format, detail } => (
            STATUS_SERIALIZE,
            serde_json::json!({
                "class": "SerializeError",
                "message": error.to_string(),
                "format": format.name(),
                "detail": detail,
            }),
        ),
    }
}

/// Writes the invalid-argument body to `out_meta` and clears `out_bytes`.
fn write_invalid_argument(
    out_bytes: *mut ClaricleBuf,
    out_meta: *mut ClaricleBuf,
    message: &str,
) -> i32 {
    let body = serde_json::json!({ "class": "ArgumentError", "message": message });
    write_bytes(out_bytes, Vec::new(), STATUS_INVALID_ARGUMENT);
    write_bytes(
        out_meta,
        body.to_string().into_bytes(),
        STATUS_INVALID_ARGUMENT,
    )
}

/// Hands the bytes to the caller and records them in `out`. An empty body
/// records the zeroed buffer, which `claricle_v1_free` releases harmlessly.
fn write_bytes(out: *mut ClaricleBuf, bytes: Vec<u8>, status: i32) -> i32 {
    if out.is_null() {
        return status;
    }
    let written = if bytes.is_empty() {
        ClaricleBuf::EMPTY
    } else {
        let mut bytes = bytes.into_boxed_slice();
        let ptr = bytes.as_mut_ptr();
        let len = bytes.len();
        std::mem::forget(bytes);
        ClaricleBuf { ptr, len }
    };
    unsafe {
        std::ptr::write(out, written);
    }
    status
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The smallest SVG the hub converts faithfully to a PNG: one filled
    /// rectangle, no device-space fields and no unmodeled content.
    const SIMPLE_SVG: &[u8] =
        b"<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"16\" height=\"16\">\
<rect width=\"16\" height=\"16\" fill=\"#000000\"/></svg>";

    #[test]
    fn format_codes_round_trip_in_order() {
        for (index, format) in FORMATS.iter().enumerate() {
            assert_eq!(format_from_code(index as i32), Some(*format));
        }
        assert_eq!(format_from_code(8), None);
        assert_eq!(format_from_code(-1), None);
    }

    #[test]
    fn formats_are_the_documented_names() {
        let names: Vec<&str> = FORMATS.iter().map(|format| format.name()).collect();
        assert_eq!(
            names,
            ["svg", "emf", "cgm", "pdf", "ps", "png", "dib", "qr"]
        );
    }

    #[test]
    fn matrix_has_one_row_per_format_and_excludes_same_format() {
        for from in FORMATS {
            let row: Vec<&str> = FORMATS
                .iter()
                .filter(|&&to| claricle::supports(from, to))
                .map(|format| format.name())
                .collect();
            assert!(!row.contains(&from.name()), "{from} row names itself");
            if from == Format::Png || from == Format::Dib {
                for vector in ["svg", "emf", "cgm", "pdf", "ps"] {
                    assert!(!row.contains(&vector), "{from} -> {vector} unadvertised");
                }
            }
        }
    }

    #[test]
    fn conversion_path_reports_success_and_empty_loss() {
        let (status, bytes, meta) = run_convert(SIMPLE_SVG, 0, 5);
        assert_eq!(status, STATUS_OK);
        assert!(bytes.starts_with(b"\x89PNG\r\n\x1a\n"), "not PNG bytes");
        let meta: serde_json::Value = serde_json::from_slice(&meta).unwrap();
        assert_eq!(meta, serde_json::json!({ "loss": [] }));
    }

    #[test]
    fn conversion_path_reports_projection_loss() {
        // SVG with a text element: the rasterizer does not model text runs,
        // so the hub answers a loud projection loss.
        let svg = b"<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"16\" height=\"16\">\
<text x=\"1\" y=\"10\">hi</text></svg>";
        let (status, bytes, meta) = run_convert(svg, 0, 5);
        assert_eq!(status, STATUS_PROJECTION);
        assert!(bytes.is_empty());
        let meta: serde_json::Value = serde_json::from_slice(&meta).unwrap();
        assert_eq!(meta["class"], "ProjectionError");
        let loss = meta["loss"].as_array().unwrap();
        assert!(!loss.is_empty());
        assert!(loss[0]["code"].is_string());
        assert!(loss[0]["detail"].is_string());
    }

    #[test]
    fn conversion_path_reports_unsupported_for_same_format() {
        let (status, bytes, meta) = run_convert(SIMPLE_SVG, 0, 0);
        assert_eq!(status, STATUS_UNSUPPORTED);
        assert!(bytes.is_empty());
        let meta: serde_json::Value = serde_json::from_slice(&meta).unwrap();
        assert_eq!(meta["class"], "UnsupportedConversion");
        assert_eq!(meta["from"], "svg");
        assert_eq!(meta["to"], "svg");
    }

    #[test]
    fn conversion_path_reports_decode_failure() {
        let (status, bytes, meta) = run_convert(b"not a png at all", 5, 6);
        assert_eq!(status, STATUS_DECODE);
        assert!(bytes.is_empty());
        let meta: serde_json::Value = serde_json::from_slice(&meta).unwrap();
        assert_eq!(meta["class"], "DecodeError");
        assert_eq!(meta["format"], "png");
    }

    #[test]
    fn conversion_path_reports_invalid_argument() {
        let (status, bytes, meta) = run_convert(SIMPLE_SVG, 99, 0);
        assert_eq!(status, STATUS_INVALID_ARGUMENT);
        assert!(bytes.is_empty());
        let meta: serde_json::Value = serde_json::from_slice(&meta).unwrap();
        assert_eq!(meta["class"], "ArgumentError");
    }

    /// Drives the same respond path the extern entry point uses, with
    /// owned buffers the test reads and releases.
    fn run_convert(input: &[u8], from: i32, to: i32) -> (i32, Vec<u8>, Vec<u8>) {
        let mut out_bytes = ClaricleBuf::EMPTY;
        let mut out_meta = ClaricleBuf::EMPTY;
        let status = unsafe {
            claricle_v1_convert(
                input.as_ptr(),
                input.len(),
                from,
                to,
                &mut out_bytes,
                &mut out_meta,
            )
        };
        let bytes = unsafe { copy_and_free(&mut out_bytes) };
        let meta = unsafe { copy_and_free(&mut out_meta) };
        (status, bytes, meta)
    }

    unsafe fn copy_and_free(buf: &mut ClaricleBuf) -> Vec<u8> {
        let bytes = if buf.ptr.is_null() || buf.len == 0 {
            Vec::new()
        } else {
            slice::from_raw_parts(buf.ptr, buf.len).to_vec()
        };
        claricle_v1_free(buf);
        bytes
    }

    #[test]
    fn formats_and_matrix_answer_json() {
        let mut out = ClaricleBuf::EMPTY;
        let status = unsafe { claricle_v1_formats(&mut out) };
        assert_eq!(status, STATUS_OK);
        let body = unsafe { copy_and_free(&mut out) };
        let names: Vec<String> = serde_json::from_slice(&body).unwrap();
        assert_eq!(names[0], "svg");
        assert_eq!(names.len(), FORMATS.len());

        let mut out = ClaricleBuf::EMPTY;
        let status = unsafe { claricle_v1_matrix(&mut out) };
        assert_eq!(status, STATUS_OK);
        let body = unsafe { copy_and_free(&mut out) };
        let matrix: serde_json::Value = serde_json::from_slice(&body).unwrap();
        assert_eq!(matrix["png"], serde_json::json!(["dib", "qr"]));
        assert_eq!(
            matrix["qr"],
            serde_json::json!(["svg", "emf", "cgm", "pdf", "ps", "png", "dib"])
        );
    }

    #[test]
    fn abi_version_is_one() {
        assert_eq!(claricle_v1_abi_version(), 1);
    }
}
