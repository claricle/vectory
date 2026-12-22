# frozen_string_literal: true

require "spec_helper"

RSpec.describe Eikogram::Svg::Vector do
  let(:svg_path) { "spec/examples/svg2emf/img.svg" }

  describe "#to_uri" do
    let(:vector) { Eikogram::Svg::Svg.from_path(svg_path) }

    it "returns Datauri object" do
      expect(vector.to_uri).to be_a(Eikogram::Svg::Datauri)
    end
  end

  describe "#write" do
    let(:image) { Eikogram::Svg::Svg.from_path(svg_path) }

    context "no arg" do
      it "saves to a temporary directory" do
        expect(image.write.path).to include(Dir.tmpdir)
      end
    end

    context "path provided" do
      it "saves to the provided path" do
        Dir.mktmpdir do |tmp_dir|
          provided_path = File.join(tmp_dir, "image.svg")
          expect(image.write(provided_path).path).to eq provided_path
        end
      end
    end

    context "created from path and no arg provided" do
      it "saves to a temporary directory" do
        expect(image.write.path).to include(Dir.tmpdir)
      end
    end

    context "written two times without arg" do
      it "writes to the same path" do
        initial_path = image.write.path
        expect(image.write.path).to eq initial_path
      end
    end

    context "binary content" do
      let(:bytes) { "\x01\x00\x00\x00\x58\x00\x00\x00\x1A\x00\x00\x00\r\n\x1A".b }

      it "writes every byte unmodified" do
        Dir.mktmpdir do |tmp_dir|
          path = File.join(tmp_dir, "image.bin")
          Eikogram::Svg::Png.from_content(bytes).write(path)

          expect(File.size(path)).to eq bytes.bytesize
          expect(File.binread(path)).to eq bytes
        end
      end
    end
  end

  describe "#path" do
    let(:image) { Eikogram::Svg::Svg.from_path(svg_path) }

    context "created from path" do
      it "raises error that it is not written to disk" do
        expect { image.path }.to raise_error(Eikogram::Svg::NotWrittenToDiskError)
      end
    end

    context "written to disk" do
      before { image.write }

      it "returns path on a disk" do
        expect(image.path).to include(Dir.tmpdir)
      end
    end
  end

  describe "#size" do
    let(:image) { Eikogram::Svg::Svg.from_path(svg_path) }

    it "returns content size" do
      expect(image.size).to eq image.content.bytesize
    end
  end

  describe "#file_size" do
    let(:image) { Eikogram::Svg::Svg.from_path(svg_path) }

    context "not written to disk" do
      it "raises not-written error" do
        expect { image.file_size }
          .to raise_error(Eikogram::Svg::NotWrittenToDiskError)
      end
    end

    context "written to disk" do
      before { image.write }

      it "returns file size" do
        expect(image.file_size).to be_positive
      end
    end
  end
end
