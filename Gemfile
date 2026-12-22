# frozen_string_literal: true

source "https://rubygems.org"

# Specify your gem's dependencies in eikogram-svg.gemspec
gemspec

gem "asciidoctor", "~> 2.0", group: :development
gem "canon", "~> 0.1.7"
gem "connection_pool", "~> 2.0"
# Required directly by lib/eikogram/svg/emf.rb and the CLI. The published
# eikogram-emfsvg 0.1.6 still depends on the retired emf gem (whose executable
# collides with eikogram-emf at install time); this development entry covers the
# in-repo bundle until the eikogram-emfsvg release that depends on eikogram-emf.
gem "eikogram-emf", "~> 0.2"
gem "nokogiri" # dev-only: exercises SvgMapping's duck-typed document-object input (metanorma passes Nokogiri docs)
gem "openssl", "~> 3.0"
gem "rake"
gem "rdoc", groups: %i[development test]
gem "rspec"
gem "rubocop"
gem "rubocop-performance"
gem "rubocop-rake"
gem "rubocop-rspec"

gem "eikopixel-png", "~> 0.2.0", group: :test
gem "svg_conform", "~> 0.2.13", group: :test

# The vendored-cdylib skeleton's platform table (rakelib/native.rake)
gem "rb_sys", "~> 0.9"
