# eikogram-cli — the `eikogram` command (Rust)

The Rust half of the `eikogram` vector-family CLI
(eikogram/eikogram-svg-ruby#177): one binary, `eikogram`, that validates
vector graphics files by format.

```sh
eikogram validate FILE... [--profile NAME] [--json]
eikogram formats [--json]
eikogram profiles [--json]
eikogram --version
```

## `validate`

`validate` detects each file's format from its bytes — SVG, PDF, CGM
(binary or clear text), EMF, PostScript/EPS — and runs the Rust validator
that exists for that format in the family crates:

| Format | Rust validator | Profiles |
|---|---|---|
| PDF | `eikogram-pdf` `conformance` lens | `pdfa4`, `pdfua2`, `wtpdf` |
| CGM | `eikogram-cgm` `webcgm` (WebCGM 2.1) | `webcgm21` |
| SVG | none yet — the Ruby gem `eikogram-svg-conform` validates SVG | — |
| EMF | none yet — the Ruby gem `eikogram-emf` has `Eikogram::Emf::Conformance` | — |
| PostScript/EPS | none yet — the Ruby gem `eikogram-postscript` has `Eikogram::Postscript.validate` | — |

Where no Rust validator exists the file's status is `no_validator`, never
`conformant`: the report says so and includes the parse-level check, and
the command exits 2. Without `--profile`, PDF runs the structural parse
check and CGM runs the WebCGM 2.1 profile.

## Exit codes

| Code | Meaning |
|---|---|
| 0 | every file validated conformant (warnings do not fail a file) |
| 1 | at least one file is nonconformant (the validator reported an error) |
| 2 | the command could not validate: usage error, unreadable file, undetected format, unknown profile, or no Rust validator for the format |

## Build and test

```sh
cargo test -p eikogram-cli
cargo clippy -p eikogram-cli --all-targets -- -D warnings
cargo fmt --all -- --check
```
