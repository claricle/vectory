# frozen_string_literal: true

require "spec_helper"
require "svgpng"
require "tmpdir"

RSpec.describe Eikogram::Svg::FontManifest do
  let(:directory) { Dir.mktmpdir }
  let(:manifest_path) { File.join(directory, "config", "fonts.yml") }
  let(:svg) { Eikogram::Svg::Svg.from_content('<svg xmlns="http://www.w3.org/2000/svg" width="2" height="3"/>') }
  let(:manifest) { described_class.load(manifest_path) }

  before do
    FileUtils.mkdir_p(File.join(directory, "config", "fonts"))
    %w[Sans.ttf Bold.ttf Symbols.ttf].each do |name|
      File.binwrite(File.join(directory, "config", "fonts", name), "bytes of #{name}")
    end
    File.write(manifest_path, <<~YAML)
      fonts:
        Example Sans:
          - fonts/Sans.ttf
          - fonts/Bold.ttf
      fallback_fonts:
        - fonts/Symbols.ttf
    YAML
    allow(Svgpng::FontFace).to receive(:new) { |bytes:, source_id:| [bytes, File.basename(source_id)] }
  end

  after { FileUtils.remove_entry(directory) }

  describe ".load" do
    it "reads families and ordered fallbacks, resolving paths relative to the YAML file" do
      base = File.join(File.expand_path(directory), "config", "fonts")
      expect(manifest.families).to eq("Example Sans" => [File.join(base, "Sans.ttf"), File.join(base, "Bold.ttf")])
      expect(manifest.fallbacks).to eq([File.join(base, "Symbols.ttf")])
    end

    it "builds renderer faces for #fonts and #fallback_fonts" do
      expect(manifest.fonts).to eq(
        "Example Sans" => [["bytes of Sans.ttf", "Sans.ttf"], ["bytes of Bold.ttf", "Bold.ttf"]],
      )
      expect(manifest.fallback_fonts).to eq([["bytes of Symbols.ttf", "Symbols.ttf"]])
    end

    it "does not depend on the working directory" do
      Dir.chdir(Dir.tmpdir) do
        expect(described_class.load(manifest_path).fallbacks.map { |p| File.basename(p) }).to eq(["Symbols.ttf"])
      end
    end

    it "raises when a font file is missing" do
      File.write(manifest_path, "fonts:\n  Example Sans:\n    - fonts/Missing.ttf\n")
      expect { described_class.load(manifest_path) }
        .to raise_error(Eikogram::Svg::FontManifestError, /Font file not found: .*Missing\.ttf/)
    end

    it "raises when a fallback font file is missing" do
      File.write(manifest_path, "fallback_fonts:\n  - fonts/Missing.ttf\n")
      expect { described_class.load(manifest_path) }
        .to raise_error(Eikogram::Svg::FontManifestError, /Missing\.ttf/)
    end

    it "raises when the manifest file is missing" do
      expect { described_class.load(File.join(directory, "none.yml")) }
        .to raise_error(Eikogram::Svg::FontManifestError, /not found/)
    end

    it "raises on invalid YAML structure" do
      File.write(manifest_path, "- just\n- a list\n")
      expect { described_class.load(manifest_path) }
        .to raise_error(Eikogram::Svg::FontManifestError, /mapping/)
    end

    it "raises FontManifestError on YAML that does not parse" do
      File.write(manifest_path, "fonts: [\n")
      expect { described_class.load(manifest_path) }
        .to raise_error(Eikogram::Svg::FontManifestError, /not valid YAML/)
    end

    it "resolves YAML anchors and aliases" do
      File.write(manifest_path, <<~YAML)
        fonts:
          Example Sans: &sans
            - fonts/Sans.ttf
          Example Copy: *sans
        fallback_fonts:
          - fonts/Symbols.ttf
      YAML
      expect(manifest.families["Example Copy"]).to eq(manifest.families["Example Sans"])
    end

    it "raises FontManifestError for a key YAML reads as a Date" do
      File.write(manifest_path, "fonts:\n  2024-01-01:\n    - fonts/Sans.ttf\n")
      expect { described_class.load(manifest_path) }
        .to raise_error(Eikogram::Svg::FontManifestError, /Date/)
    end

    it "raises FontManifestError for a key YAML reads as a Symbol" do
      File.write(manifest_path, ":fonts:\n  Example Sans:\n    - fonts/Sans.ttf\n")
      expect { described_class.load(manifest_path) }
        .to raise_error(Eikogram::Svg::FontManifestError, /Symbol/)
    end

    it "raises when a family lists no font files" do
      File.write(manifest_path, "fonts:\n  Example Sans:\n")
      expect { described_class.load(manifest_path) }
        .to raise_error(Eikogram::Svg::FontManifestError, /Example Sans has no font files/)
    end

    it "raises when a family lists an empty set of font files" do
      expect { described_class.new(families: { "Example Sans" => [] }) }
        .to raise_error(Eikogram::Svg::FontManifestError, /Example Sans has no font files/)
    end

    it "raises when a family name is a YAML null" do
      File.write(manifest_path, "fonts:\n  ~:\n    - fonts/Sans.ttf\n")
      expect { described_class.load(manifest_path) }
        .to raise_error(Eikogram::Svg::FontManifestError, /blank font family name/)
    end

    it "raises when a family name is blank" do
      expect { described_class.new(families: { "  " => ["Sans.ttf"] }, base_dir: File.join(directory, "config", "fonts")) }
        .to raise_error(Eikogram::Svg::FontManifestError, /blank font family name/)
    end

    it "accepts an empty manifest" do
      File.write(manifest_path, "")
      empty = described_class.load(manifest_path)
      expect([empty.fonts, empty.fallback_fonts]).to eq([{}, []])
    end
  end

  describe "#to_png with font_manifest:" do
    let(:rendered) { [] }

    before do
      allow(Svgpng).to receive(:render) do |content, **options|
        rendered << [content, options]
        instance_double(Svgpng::Result, png_bytes: "png".b, warnings: [])
      end
    end

    it "renders SVG with the manifest's faces" do
      svg.to_png(font_manifest: manifest)
      expect(rendered).to eq(
        [[svg.content, { profile: {}, fonts: manifest.fonts, fallback_fonts: manifest.fallback_fonts }]],
      )
    end

    it "rejects a manifest together with fonts:" do
      expect { svg.to_png(font_manifest: manifest, fonts: {}) }.to raise_error(ArgumentError, /not both/)
    end

    it "rejects a manifest together with fallback_fonts:" do
      expect { svg.to_png(font_manifest: manifest, fallback_fonts: []) }.to raise_error(ArgumentError, /not both/)
    end

    it "raises an Eikogram error, not the renderer's, when a manifest font file is empty" do
      allow(Svgpng::FontFace).to receive(:new).and_call_original
      File.binwrite(File.join(directory, "config", "fonts", "Empty.ttf"), "")
      File.write(manifest_path, "fallback_fonts:\n  - fonts/Empty.ttf\n")
      expect { svg.to_png(font_manifest: manifest) }.to raise_error(Eikogram::Svg::FontError)
    end

    it "defaults to no fonts when nothing is given" do
      svg.to_png
      expect(rendered).to eq([[svg.content, { profile: {}, fonts: {}, fallback_fonts: [] }]])
    end
  end
end
