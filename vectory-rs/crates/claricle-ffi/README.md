# claricle-ffi — the one C ABI over the claricle hub models

The single Fiddle-loadable cdylib behind the Ruby gems' native engines
(eikogram/eikogram-svg-ruby#143): the two former FFI crates, `vectory-ffi` and
`eikogram-ffi`, collapsed into one crate. Both C ABI symbol families are
kept intact — the SVG model family (`vectory_v1_*`) and the EMF → drawing
family (`eikogram_v1_*`) — alongside the hub conversion family
(`claricle_v1_*`).

## Binding decision

**Fiddle + cdylib, svgpng-style — not an rb-sys gem extension.** The org has
both precedents; the native lanes take the lighter one:

* `fiddle` is stdlib: the optional native lane adds **zero** runtime gem
  dependencies, and a plain source install never needs a Rust toolchain. An
  rb-sys extension would put a compile requirement on every install (or
  force the platform-gem matrix to exist before the lane is usable at all).
* The ABI passes structs through caller-allocated pointers and returns plain
  `int32` statuses — the convention Fiddle handles without struct-return
  tricks, proven by svgpng's shipped binding on all seven platform targets
  eikogram-svg already depends on.
* The vendored-cdylib skeleton still follows the etassia-rs machinery:
  `rakelib/native.rake` builds with the rb-sys toolchain table
  (`RbSys::ToolchainInfo`) for `CARGO_BUILD_TARGET`-style cross builds,
  vendors the dylib into `lib/eikogram/svg/native/`, and packages platform gems.
  rb-sys is build-time tooling there, never a runtime dependency.
* One binding style across the program: the parse lane (emf-ffi, snapshot
  v1→v3 in claricle/emf) and this cdylib's EMF render lane agree on plain
  `int32` statuses, caller-allocated output buffers, and the copy-then-free
  ownership discipline. The render contract is documented as snapshot v4
  beside the earlier snapshots: `emf-rs/crates/emf-ffi/snapshot-v4.md` in
  claricle/emf.

## The SVG model family — `vectory_v1_*`

The native engine behind the Ruby gem's runtime switch (`Eikogram::Svg::Runtime`,
`lib/eikogram/svg/runtime.rb`): decode + serialize with the two serializer
profiles, and the transform pipeline.

```c
typedef struct VectoryBuf { uint8_t *ptr; size_t len; } VectoryBuf;

int32_t vectory_v1_roundtrip(const char *input, size_t input_len,
                             int32_t profile, VectoryBuf *out);
int32_t vectory_v1_pipeline(const char *input, size_t input_len,
                            const char *spec, size_t spec_len,
                            VectoryBuf *out);
void    vectory_v1_free(VectoryBuf *out);
```

* status `0` — success; `out` holds the result bytes.
* status nonzero — failure; `out` holds JSON `{"class": ..., "message": ...}`
  where `class` names the Ruby error class the loader raises
  (`ParsingError`, `ArgumentError`, `ConversionError`,
  `ForbiddenExternalReferenceError`).
* The native side owns `out`'s bytes until `vectory_v1_free`; Ruby copies
  them out first and always frees (the svgpng ownership discipline).

`profile`: `0` = `RubyXml` (the eikogram-svg writer's bytes), `1` =
`EmfsvgSvgBuilder` (emfsvg's renderer serializer bytes).

`spec` (pipeline): the canonical step spec both lanes interpret —
`{"steps": [{"name": "graft_into", "host_content": ...}, {"name":
"disambiguate", "index": 1, "duplicate_ids": {...}}, {"name":
"suffix_classes", "index": 1}, {"name": "bind_namespaces", "namespaces":
{"bind": {...}, "unbind": [...], "remap": {...}}}]}`.
`lib/eikogram/svg/runtime_steps.rb` in the gem keeps the Ruby interpretation of
the same shape.

### Statuses

| code | meaning |
| ---- | ------- |
| 0 | success |
| 1 | invalid argument (bad UTF-8, unknown profile, malformed spec) |
| 2 | parsing (XML rejected; class `ParsingError` / `ForbiddenExternalReferenceError`) |
| 3 | transform (sequence, scope, namespace requests; class `ArgumentError` / `ConversionError`) |

## The EMF → drawing family — `eikogram_v1_*`

The native render engine behind the Ruby gem's runtime switch
(`Emfsvg::Runtime`, claricle/emf#91): EMF metafile bytes in, the emfsvg
renderer's SVG bytes out. The conversion is the full landed pipeline,
composed here — never re-implemented:

```text
EMF bytes -> eikogram-emf (the EMF model, claricle/emf)
          -> its eikogram projection (the VIM, ToDrawing)
          -> eikogram-svg (its eikogram module, EmfsvgSvgBuilder profile)
          -> SVG bytes
```

```c
typedef struct EikogramBuf { uint8_t *ptr; size_t len; } EikogramBuf;

int32_t eikogram_v1_abi_version(void);
int32_t eikogram_v1_render_emf(const uint8_t *emf, size_t emf_len,
                               EikogramBuf *out);
void    eikogram_v1_free(EikogramBuf *out);
```

* status `0` — success; `out` holds the SVG bytes.
* status nonzero — failure; `out` holds JSON `{"class": ..., "message": ...}`
  where `class` names the Ruby error class the loader raises:
  `ParseError` (the eikogram-emf parse failure), `RenderError` /
  `ResourceLimitError` (the projection's raised conditions), `RenderError`
  for the SVG model's serialization failures.
* The native side owns `out`'s bytes until `eikogram_v1_free`; Ruby copies
  them out first and always frees (the svgpng ownership discipline).
* A null `emf` with `emf_len == 0` reads as the empty input and answers the
  named parse failure — EMF is binary, so unlike the `vectory_v1_*` family
  there is no UTF-8 gate on the input.

### Statuses

| code | meaning    | error-body `class` names                      |
| ---- | ---------- | --------------------------------------------- |
| 0    | success    | —                                             |
| 1    | bad call   | `ArgumentError`                               |
| 2    | parse      | `ParseError` (the eikogram-emf parse failure)  |
| 3    | render     | `RenderError`, `ResourceLimitError`           |
| 4    | serialize  | `RenderError` (the SVG model's error)         |

### Versioning evolution

The C ABI is version 1, checked by the loader before its first call.
Evolution follows the snapshot v1→v3 pattern: new capability means a NEW
suffixed entry point (old ones keep their bytes), never an in-place change.
Planned on that pattern: options transport (the renderer's
width/height/namespace) and the reverse SVG→EMF direction (claricle/emf#90).

## The hub family — `claricle_v1_*`

The native conversion lane behind the claricle gem (claricle/claricle#146):
`claricle::convert` over the hub's 8x8 format matrix, carrying the loss
report across the boundary.

```c
typedef struct ClaricleBuf { uint8_t *ptr; size_t len; } ClaricleBuf;

int32_t claricle_v1_abi_version(void);
int32_t claricle_v1_convert(const uint8_t *input, size_t input_len,
                            int32_t from, int32_t to,
                            ClaricleBuf *out_bytes, ClaricleBuf *out_meta);
int32_t claricle_v1_formats(ClaricleBuf *out);
int32_t claricle_v1_matrix(ClaricleBuf *out);
void    claricle_v1_free(ClaricleBuf *out);
```

### Format codes

The wire codes follow the source format names in this order, which is also
what `claricle_v1_formats` lists as a JSON array:

| code | format |
| ---- | ------ |
| 0    | `svg`  |
| 1    | `emf`  |
| 2    | `cgm`  |
| 3    | `pdf`  |
| 4    | `ps`   |
| 5    | `png`  |
| 6    | `dib`  |
| 7    | `qr`   |

`claricle_v1_formats` answers the names as a JSON array in code order, so
the Ruby loader derives its code table from the library instead of
transcribing this table. `claricle_v1_matrix` answers a JSON object mapping
each source format name to the array of target names it converts to, derived
from `claricle::supports`.

### Statuses

| code | meaning          | error-body `class`      |
| ---- | ---------------- | ----------------------- |
| 0    | success          | —                       |
| 1    | invalid argument | `ArgumentError`         |
| 2    | unsupported pair | `UnsupportedConversion` |
| 3    | decode failure   | `DecodeError`           |
| 4    | projection loss  | `ProjectionError`       |
| 5    | serialize fail   | `SerializeError`        |

* status `0` — `out_bytes` holds the converted bytes; `out_meta` holds JSON
  `{"loss": [{"code": ..., "detail": ...}]}` (an empty array when the
  conversion was faithful).
* status nonzero — `out_bytes` is the zeroed buffer; `out_meta` holds JSON
  `{"class": ..., "message": ...}`. A `ProjectionError` body additionally
  carries the refused projection's `"loss"` array; decode and serialize
  bodies carry `"format"` and `"detail"`.
* The native side owns both buffers until `claricle_v1_free`; Ruby copies
  them out first and always frees (the svgpng ownership discipline).
