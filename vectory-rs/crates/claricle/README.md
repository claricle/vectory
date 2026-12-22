# claricle — the claricle hub

The single conversion entry point over the format models and the super-models
(architecture: claricle/claricle#125):

```rust
let (bytes, report) = claricle::convert(input, Format::Svg, Format::Pdf)?;
```

Every conversion composes through a super-model — the Eikogram Drawing Model
(`eikogram`) for vector formats, the Eikogram Pixel Model (`eikopixel`) for
raster formats — and returns the converted bytes plus a `LossReport`
(faithful or loud).

## Format coverage

| from \ to | `svg` | `emf` | `cgm` | `pdf` | `ps` | `png` | `dib` |
|-----------|-------|-------|-------|-------|------|-------|-------|
| `svg`     | —     | YES   | YES   | YES   | —    | —     | —     |
| `emf`     | YES   | —     | YES   | YES   | —    | —     | —     |
| `cgm`     | YES   | YES   | —     | YES   | —    | —     | —     |
| `pdf`     | YES   | YES   | YES   | —     | —    | —     | —     |
| `ps`      | —     | —     | —     | —     | —    | —     | —     |
| `png`     | —     | —     | —     | —     | —    | —     | YES   |
| `dib`     | —     | —     | —     | —     | —    | YES   | —     |

`YES` marks a pair wired in the hub; every wired pair is faithful-or-loud at
run time (see below). `—` answers `Error::Unsupported`.

### Vector lane (`svg`, `emf`, `cgm`, `pdf`)

Every ordered vector pair composes `source -> Drawing -> target` through the
`ToDrawing` / `FromDrawing` projections:

| format | source decode `ToDrawing` | target encode `FromDrawing` |
|--------|---------------------------|-----------------------------|
| `svg`  | `eikogram-svg` (`SvgSource`, the emfsvg-parity ingest) | `eikogram-svg` (`Document::from_drawing`, `EmfsvgSvgBuilder` profile) |
| `emf`  | `claricle-emf` 0.1.0 | `claricle-emf` 0.1.0 (`drawing_to_emf`) |
| `cgm`  | `eikogram-cgm` 0.1.0 (binary and clear-text encodings) | `eikogram-cgm` 0.1.0 |
| `pdf`  | `eikogram-pdf` 0.1.0 (first page) | `eikogram-pdf` 0.1.0 (`drawing_to_document`, `to_bytes`) |

### Raster lane (`png`, `dib`)

`png <-> dib` composes through the `eikopixel` 0.1.0 `Surface` with the
published `claricle-png` 0.2.0 and `claricle-dib` 0.1.0 format models
(`ToSurface` / `FromSurface`).

Vector <-> raster pairs (rasterization and tracing) have no projection yet
and answer `Error::Unsupported`.

### Not yet wired

* **PostScript (`ps`)** — the published `eikogram-postscript` 0.1.0 crate
  ships the lexer, token stream, DSC parser, and serializer, but no
  `eikogram` drawing projection; every `ps` pair answers `Error::Unsupported`
  until that projection lands.
* **QR** — the `eikomatrix` super-model has not landed; the hub exposes no QR
  format yet.
* Same-format pairs are not conversions and answer `Error::Unsupported`.

## Loss semantics

A projection that cannot run without loss answers `Error::Projection`
carrying the `LossReport`; nothing is dropped silently. With the published
projections some wired pairs are loud for ordinary content:

* `svg -> cgm` and `svg -> pdf` — the SVG ingest carries device-space fields
  and provenance payloads the CGM/PDF lowerings refuse (`cgm-lower-draw-field`,
  `run-device-paint`);
* `emf -> cgm` — the EMF projection carries stroke line style
  (`cgm-lower-line-style`); a `pdf -> cgm` conversion with stroke state is
  loud for the same reason;
* `cgm -> pdf` — circles and ellipses lower as cubic Béziers
  (`shape-approximated`).
