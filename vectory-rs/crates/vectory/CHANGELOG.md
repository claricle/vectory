# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Other

- Publish the vectory-rs crates: versions 0.1.0, release-plz wiring
- Reverse lane: the vectory self-close expectations for the emfsvg profile (emf#90)
- Reverse lane: the closed-form wide tag close (emf#90)
- Reverse lane: the reference's self-close and open-tag whitespace quirks (emf#90)
- Reverse lane: exact provenance templates, clip intervals, quirk leads, the rect scan boundary (emf#90)
- Fix the Rust lane: fmt, clippy, and while-let conversions
- Document the manipulation layer in the crate docs
- Gate the input policy, SVG datauri and file sniff ports
- Gate the transform pipeline against vectory's specs
- Gate the renamer ports against vectory's specs
- Gate the mapping/graft ports against vectory's specs
- Port DOM manipulation semantics from the Ruby layer (lane 2)
- Rustfmt the workspace
- Corpus gates and serializer-rule tests, Ruby parity spec
- SVG model workspace with decode/serialize (lane 1 skeleton)
