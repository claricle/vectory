# frozen_string_literal: true

require_relative "lib/eikogram/svg/version"

Gem::Specification.new do |spec|
  spec.name          = "eikogram-svg"
  spec.version       = Eikogram::Svg::VERSION
  spec.authors       = ["Ribose Inc."]
  spec.email         = ["open.source@ribose.com"]

  spec.summary       = "Pairwise vector image conversions."
  spec.description   = <<~DESCRIPTION
    Eikogram::Svg performs pairwise vector image conversions for common
    vector image formats, such as SVG, EMF, EPS and PS, with PNG output via
    svgpng prebuilt native packages on arm64-darwin, x86_64-darwin, x86_64-linux,
    aarch64-linux, x86_64-linux-musl, aarch64-linux-musl and x64-mingw-ucrt. Its portable
    shell package preserves installation elsewhere and reports unsupported PNG output.
  DESCRIPTION

  spec.homepage = "https://github.com/eikogram/eikogram-svg-ruby"
  spec.post_install_message = <<~MESSAGE
    The vectory gem has been renamed to eikogram-svg; the vectory name is
    retired. The claricle gem (https://github.com/claricle/claricle) is the
    Ruby hub and CLI -- conversion routing lives there. See
    https://github.com/eikogram/eikogram-svg-ruby/issues/159
  MESSAGE
  spec.metadata["source_code_uri"] = spec.homepage
  spec.metadata["bug_tracker_uri"] = "#{spec.homepage}/issues"
  spec.metadata["changelog_uri"] = "#{spec.homepage}/releases"
  spec.metadata["wiki_uri"] = "#{spec.homepage}/wiki"
  spec.metadata["rubygems_mfa_required"] = "true"

  spec.bindir        = "exe"
  spec.executables   = ["eikogram-svg"]
  spec.require_paths = ["lib"]
  spec.files         = `git ls-files -z`.split("\x0").reject do |f|
    f.match(%r{^(bin|spec|TODO\.[^/]+)/})
  end
  # Binaries are never tracked in git, and the ruby (source) gem stays
  # slim: the claricle-ffi cdylib is vendored ONLY into platform gems by
  # the cross-gem build (rakelib/native.rake's native:<platform> tasks,
  # which set EIKOGRAM_SVG_VENDOR_CDYLIB=1), never by a plain `gem build`.
  spec.files.reject! do |f|
    f =~ /\.(dll|so|dylib)\Z/ &&
      !(ENV["EIKOGRAM_SVG_VENDOR_CDYLIB"] == "1" &&
        f =~ %r{\Alib/eikogram/svg/native/(?:libclaricle_ffi|claricle_ffi)\.(?:so|dylib|dll)\Z})
  end
  spec.license = "BSD-3-Clause"
  spec.required_ruby_version = ">= 3.2"

  spec.add_dependency "base64"
  spec.add_dependency "crass", "~> 1.0", ">= 1.0.7"
  spec.add_dependency "eikogram-emf", "~> 0.2"
  spec.add_dependency "eikogram-emfsvg", "~> 0.1", ">= 0.1.2"
  spec.add_dependency "eikogram-pdf", "~> 0.8", ">= 0.8.13"
  spec.add_dependency "eikogram-postsvg", "~> 0.3"
  spec.add_dependency "image_size", ">= 3.2.0"
  spec.add_dependency "leptris", "~> 1.10.1"
  spec.add_dependency "marcel", "~> 2.1.0"
  spec.add_dependency "svgpng", "~> 0.1.0"
  spec.add_dependency "thor", "~> 1.0"
  spec.add_dependency "yeptris", "~> 0.6.56"
end
