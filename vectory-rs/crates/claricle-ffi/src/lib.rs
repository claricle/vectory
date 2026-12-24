//! # claricle-ffi — the one C ABI over the claricle hub models
//!
//! The single Fiddle-loadable cdylib behind the Ruby gems' native engines
//! (eikogram/eikogram-svg-ruby#143): the two former FFI crates, `vectory-ffi` and
//! `eikogram-ffi`, collapsed into one crate with both C ABI symbol families
//! intact, plus the claricle hub's convert family.
//!
//! ## Three symbol families, one library
//!
//! * The SVG model family (module `svg`, the `vectory_v1_*` symbols) — the
//!   native engine behind the Ruby gem's runtime switch (`Eikogram::Svg::Runtime`,
//!   lib/eikogram/svg/runtime.rb): decode + serialize with the two serializer
//!   profiles, and the transform pipeline.
//! * The EMF -> drawing family (module `emf`, the `eikogram_v1_*` symbols) —
//!   the native render engine behind the Ruby gem's runtime switch
//!   (`Emfsvg::Runtime`, claricle/emf#91): EMF metafile bytes in, the emfsvg
//!   renderer's SVG bytes out.
//! * The hub family (module `hub`, the `claricle_v1_*` symbols) — the native
//!   conversion lane behind the claricle gem (claricle/claricle#146):
//!   `claricle::convert` over the hub's 8x8 format matrix, carrying the
//!   loss report across the boundary.
//!
//! Every family keeps its exact symbol names, signatures, and behaviour;
//! the C ABI remains the one documented per module.
//!
//! ## Binding decision
//!
//! Fiddle + cdylib with a caller-allocated output buffer (the svgpng
//! precedent, proven in-org on all seven shipping targets), NOT an rb-sys
//! gem extension:
//!
//! * `fiddle` is stdlib — the optional native lane adds zero runtime gem
//!   dependencies, and a source install never needs a Rust toolchain;
//! * the ABI passes structs through caller-allocated pointers and returns
//!   plain `int32` statuses, the convention Fiddle handles without libffi
//!   struct-return tricks;
//! * the vendored-cdylib skeleton (rakelib/native.rake, rb-sys toolchain
//!   table, `lib/eikogram/svg/native/`) still backs the platform-gem builds, so
//!   the cross-gem matrix follow-up inherits the etassia-rs machinery with
//!   rb-sys as build-time tooling only.
//!
//! Each family evolves independently by a NEW suffixed entry point (old ones
//! keep their bytes), never an in-place change.

mod emf;
mod hub;
mod svg;

pub use emf::{eikogram_v1_abi_version, eikogram_v1_free, eikogram_v1_render_emf, EikogramBuf};
pub use hub::{
    claricle_v1_abi_version, claricle_v1_convert, claricle_v1_formats, claricle_v1_free,
    claricle_v1_matrix, ClaricleBuf,
};
pub use svg::{vectory_v1_free, vectory_v1_pipeline, vectory_v1_roundtrip, VectoryBuf};
