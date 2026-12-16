//! # emf88-parity — the byte-parity acceptance harness
//!
//! Binds claricle-emf's EMF-model → VIM projection and claricle-svg's
//! VIM → SVG-model projection to run THE GATE from claricle/emf#88: the full
//! projection chain must equal the Ruby renderer's SVG bytes FILE-BY-FILE
//! over the emfsvg parity corpus. This crate is the acceptance harness only —
//! no production code.

#[cfg(test)]
mod gate {
    #[test]
    fn wired() {
        // The harness compiles against both transformers; the corpus gate
        // lives in tests/parity_corpus.rs.
    }
}
