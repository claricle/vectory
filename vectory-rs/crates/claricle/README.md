# claricle — the claricle hub

The single conversion entry point over the format models and the super-models
(architecture: claricle/claricle#125):

```rust
let (bytes, report) = claricle::convert(input, Format::Svg, Format::Pdf)?;
```

Every conversion composes through a super-model — the Eikogram Drawing Model
(`eikogram`) for vector formats, the Eikogram Pixel Model (`eikopixel`) for
raster formats, and the Eikomatrix Matrix Symbol Model (`eikomatrix`) for the
QR lane — and returns the converted bytes plus a `LossReport` (faithful or
loud).

## Format coverage

| from \ to | `svg` | `emf` | `cgm` | `pdf` | `ps` | `png` | `dib` | `qr` |
|-----------|-------|-------|-------|-------|------|-------|-------|------|
| `svg`     | —     | YES   | YES   | YES   | YES  | YES   | YES   | YES  |
| `emf`     | YES   | —     | YES   | YES   | YES  | YES   | YES   | YES  |
| `cgm`     | YES   | YES   | —     | YES   | YES  | YES   | YES   | YES  |
| `pdf`     | YES   | YES   | YES   | —     | YES  | YES   | YES   | YES  |
| `ps`      | YES   | YES   | YES   | YES   | —    | YES   | YES   | YES  |
| `png`     | —     | —     | —     | —     | —    | —     | YES   | YES  |
| `dib`     | —     | —     | —     | —     | —    | YES   | —     | YES  |
| `qr`      | YES   | YES   | YES   | YES   | YES  | YES   | YES   | —    |

`YES` marks a pair wired in the hub; every wired pair is faithful-or-loud at
run time (see below). `—` answers `Error::Unsupported`.

### Vector lane (`svg`, `emf`, `cgm`, `pdf`, `ps`)

Every ordered vector pair composes `source -> Drawing -> target` through the
`ToDrawing` / `FromDrawing` projections:

| format | source decode `ToDrawing` | target encode `FromDrawing` |
|--------|---------------------------|-----------------------------|
| `svg`  | `eikogram-svg` (`SvgSource`, the emfsvg-parity ingest) | `eikogram-svg` (`Document::from_drawing`, `EmfsvgSvgBuilder` profile) |
| `emf`  | `eikogram-emf` 0.1.0 | `eikogram-emf` 0.1.0 (`drawing_to_emf`) |
| `cgm`  | `eikogram-cgm` 0.1.0 (binary and clear-text encodings) | `eikogram-cgm` 0.1.0 |
| `pdf`  | `eikogram-pdf` 0.1.0 (first page) | `eikogram-pdf` 0.1.0 (`drawing_to_document`, `to_bytes`) |
| `ps`   | `eikogram-postscript` 0.1.1 (PS/EPS source, first page) | `eikogram-postscript` 0.1.1 (`drawing_to_postscript`) |

### Raster lane (`png`, `dib`)

`png <-> dib` composes through the `eikopixel` 0.1.0 `Surface` with the
published `eikopixel-png` 0.2.0 and `eikopixel-dib` 0.1.0 format models
(`ToSurface` / `FromSurface`).

Every vector source (`svg`, `emf`, `cgm`, `pdf`, `ps`) -> `png` / `dib` composes
`source -> Drawing -> Surface -> target` through the `eikogram` 0.1.1
rasterization lane (`eikogram::raster::rasterize`, the `raster` feature) at
scale 1.0 with a transparent background: the `eikogram-svg`/`eikogram-emf`/
`eikogram-cgm`/`eikogram-pdf`/`eikogram-postscript` drawing projection, then the
rasterizer, then the `eikopixel-png` / `eikopixel-dib` surface projection.
Raster -> vector (tracing) has no projection yet and answers
`Error::Unsupported`.

### Matrix lane (`qr`)

The QR lane composes through the `eikomatrix` 0.1.0 matrix-symbol super-model:
`eikomatrix-qr` 0.1.1 projects a `QrMatrix` to and from `eikomatrix::Matrix`
(`ToMatrix` / `FromMatrix`), to and from the Eikogram Drawing Model
(`ToDrawing` / `FromDrawing`, module-unit shapes), and to and from the
`eikopixel` pixel surface (`ToSurface` / `FromSurface`).

**The `qr` byte representation.** A QR symbol is a module matrix, not a file
format, so its bytes are ambiguous; the hub fixes one canonical form:
`Format::Qr` bytes are the standalone PNG rendering of the symbol —
`eikomatrix_qr::to_png` with default options (4 pixels per module, the
symbol's quiet zone, opaque black on white). That form round-trips: the PNG
is decoded through the `eikopixel` surface and `eikomatrix_qr::from_surface`
samples the module grid back. SVG input reaches the symbol through the
drawing model: `svg -> qr` runs `SvgSource::to_drawing` and then
`QrMatrix::from_drawing` (the drawing must hold one filled shape per dark
module on a uniform quiet zone, as `qr -> svg` emits it). The standalone SVG
text of `eikomatrix_qr::to_svg` is an output rendering only and is not a hub
input; `qr -> svg` emits the hub's standard SVG through the drawing model
(`QrMatrix::to_drawing`, then the `eikogram-svg` projection).

### Not yet wired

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
  (`shape-approximated`);
* `emf -> qr` — the EMF projection lowers the drawing to path bodies the
  matrix projection does not recover as module shapes (`empty-matrix`);
  `qr -> ps` lowers the symbol's rectangles as paths (`shape-approximated`);
  every other `qr` pair is faithful for a matrix-symbol source;
* `svg -> ps` — the SVG ingest carries device-space paint and shape
  provenance the PostScript lowering refuses (`run-device-paint`,
  `shape-approximated`, `empty-paint`); `emf -> ps` splits a combined
  fill/stroke run (`paint-split`); every `ps` source pair answers the
  projection loss for content it does not model (`operator-unsupported`,
  `color-space-cmyk`, `fill-rule`, `page-multiple`);
* every vector -> raster pair — content the rasterizer does not model (text
  runs, embedded images, pattern and hatch fills, `clip-from-path`) answers
  the rasterizer's loss code (`text`, `image`, `pattern-fill`, `hatch-fill`,
  `clip-from-path`).
