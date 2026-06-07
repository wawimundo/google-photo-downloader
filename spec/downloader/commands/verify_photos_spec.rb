require "spec_helper"
require "date"

RSpec.describe Downloader::Commands::VerifyPhotos do
  include_context "with tmpdir"

  let(:config)    { build_test_config(tmpdir) }
  let(:photos_dir) { Pathname.new(tmpdir) / "photos" }

  before { photos_dir.mkpath }

  # Build a minimal valid JPEG with SOF0 marker encoding the given dimensions.
  def make_jpeg(path, width, height)
    sof = [0xFF, 0xC0,
           0x00, 0x11,
           0x08,
           (height >> 8) & 0xFF, height & 0xFF,
           (width  >> 8) & 0xFF, width  & 0xFF,
           0x03].pack("C*")
    File.binwrite(path, [0xFF, 0xD8].pack("C*") + sof)
  end

  # Build a minimal valid PNG IHDR with the given dimensions.
  def make_png(path, width, height)
    ihdr_data = [width, height].pack("NN") + [0x08, 0x02, 0x00, 0x00, 0x00].pack("C*")
    ihdr = "IHDR".b + ihdr_data
    header = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A].pack("C*")
    File.binwrite(path, header + [ihdr.bytesize].pack("N") + ihdr)
  end

  subject(:command) { described_class.new(args, config) }

  describe "dimension detection helpers" do
    let(:args) { [] }

    it "reads dimensions from a large JPEG" do
      make_jpeg("#{tmpdir}/test.jpg", 3648, 2736)
      dims = command.send(:jpeg_dimensions, Pathname.new("#{tmpdir}/test.jpg"))
      expect(dims).to eq([3648, 2736])
    end

    it "reads dimensions from a small JPEG" do
      make_jpeg("#{tmpdir}/thumb.jpg", 256, 256)
      dims = command.send(:jpeg_dimensions, Pathname.new("#{tmpdir}/thumb.jpg"))
      expect(dims).to eq([256, 256])
    end

    it "reads dimensions from a PNG" do
      make_png("#{tmpdir}/test.png", 1920, 1080)
      dims = command.send(:png_dimensions, Pathname.new("#{tmpdir}/test.png"))
      expect(dims).to eq([1920, 1080])
    end

    it "returns nil for an empty file" do
      File.write("#{tmpdir}/empty.jpg", "")
      expect(command.send(:jpeg_dimensions, Pathname.new("#{tmpdir}/empty.jpg"))).to be_nil
    end

    it "returns nil for a truncated JPEG with only SOI and no markers" do
      path = Pathname.new("#{tmpdir}/trunc.jpg")
      File.binwrite(path, [0xFF, 0xD8].pack("C*"))
      expect(command.send(:jpeg_dimensions, path)).to be_nil
    end

    it "returns nil for a JPEG with SOI followed by non-0xFF bytes (no infinite loop at EOF)" do
      require "timeout"
      path = Pathname.new("#{tmpdir}/corrupt.jpg")
      File.binwrite(path, [0xFF, 0xD8].pack("C*") + ("a" * 200))
      result = Timeout.timeout(2) { command.send(:jpeg_dimensions, path) }
      expect(result).to be_nil
    end
  end

  describe "#check_file" do
    let(:args) { [] }

    it "flags a small-dimension JPEG as :suspect" do
      make_jpeg("#{tmpdir}/thumb.jpg", 200, 200)
      expect(command.send(:check_file, Pathname.new("#{tmpdir}/thumb.jpg"))).to eq(:suspect)
    end

    it "marks a large-dimension JPEG as :ok" do
      make_jpeg("#{tmpdir}/photo.jpg", 4000, 3000)
      expect(command.send(:check_file, Pathname.new("#{tmpdir}/photo.jpg"))).to eq(:ok)
    end

    it "marks a JPEG at exactly the threshold as :ok" do
      make_jpeg("#{tmpdir}/border.jpg", 512, 512)
      expect(command.send(:check_file, Pathname.new("#{tmpdir}/border.jpg"))).to eq(:ok)
    end

    it "flags a small-dimension PNG as :suspect" do
      make_png("#{tmpdir}/icon.png", 100, 100)
      expect(command.send(:check_file, Pathname.new("#{tmpdir}/icon.png"))).to eq(:suspect)
    end

    it "marks a large PNG as :ok" do
      make_png("#{tmpdir}/shot.png", 2000, 1500)
      expect(command.send(:check_file, Pathname.new("#{tmpdir}/shot.png"))).to eq(:ok)
    end

    it "flags a tiny video as :suspect" do
      path = Pathname.new("#{tmpdir}/clip.mp4")
      File.write(path, "x" * 500)
      expect(command.send(:check_file, path)).to eq(:suspect)
    end

    it "marks a large video as :ok" do
      path = Pathname.new("#{tmpdir}/video.mp4")
      File.write(path, "x" * 2_000_000)
      expect(command.send(:check_file, path)).to eq(:ok)
    end

    it "honours --threshold override" do
      cmd = described_class.new(["--threshold", "1000"], config)
      make_jpeg("#{tmpdir}/mid.jpg", 800, 600)
      expect(cmd.send(:check_file, Pathname.new("#{tmpdir}/mid.jpg"))).to eq(:suspect)
    end
  end

  describe "#parse_filter" do
    let(:args) { [] }

    it "returns :all for nil" do
      expect(command.send(:parse_filter, nil)).to eq(:all)
    end

    it "parses MMYYYY into a date range" do
      f = command.send(:parse_filter, "012023")
      expect(f[:range]).to eq(Date.new(2023, 1, 1)..Date.new(2023, 1, 31))
    end

    it "parses MMYYYY-MMYYYY range" do
      f = command.send(:parse_filter, "012023-032023")
      expect(f[:range]).to eq(Date.new(2023, 1, 1)..Date.new(2023, 3, 31))
    end

    it "parses YYYY-MM as prefix" do
      f = command.send(:parse_filter, "2023-01")
      expect(f[:prefix]).to eq("2023-01")
    end

    it "parses YYYY-MM-DD as prefix" do
      f = command.send(:parse_filter, "2023-01-15")
      expect(f[:prefix]).to eq("2023-01-15")
    end

    it "treats an unknown string as subfolder" do
      f = command.send(:parse_filter, "my_folder")
      expect(f[:subfolder]).to eq("my_folder")
    end
  end

  describe "#collect_folders" do
    let(:args) { [] }

    before do
      %w[2023-01-01 2023-01-15 2023-02-10 2023-03-05 other_folder].each do |name|
        (photos_dir / name).mkpath
      end
    end

    it "returns all folders for :all" do
      names = command.send(:collect_folders, photos_dir, :all).map { |p| p.basename.to_s }
      expect(names).to include("2023-01-01", "2023-02-10", "other_folder")
    end

    it "filters by date range" do
      filter = { range: Date.new(2023, 1, 1)..Date.new(2023, 1, 31) }
      names = command.send(:collect_folders, photos_dir, filter).map { |p| p.basename.to_s }
      expect(names).to match_array(["2023-01-01", "2023-01-15"])
    end

    it "filters by prefix" do
      filter = { prefix: "2023-01" }
      names = command.send(:collect_folders, photos_dir, filter).map { |p| p.basename.to_s }
      expect(names).to match_array(["2023-01-01", "2023-01-15"])
    end

    it "filters by subfolder name" do
      filter = { subfolder: "other_folder" }
      names = command.send(:collect_folders, photos_dir, filter).map { |p| p.basename.to_s }
      expect(names).to eq(["other_folder"])
    end

    it "returns empty array for non-existent root" do
      result = command.send(:collect_folders, Pathname.new("#{tmpdir}/nope"), :all)
      expect(result).to be_empty
    end
  end

  describe "#run output" do
    let(:args) { ["012023"] }

    before do
      allow(config).to receive(:photos_root).and_return(photos_dir)
      jan_dir = photos_dir / "2023-01-05"
      jan_dir.mkpath
      make_jpeg("#{jan_dir}/good.jpg", 4000, 3000)
      make_jpeg("#{jan_dir}/thumb.jpg", 200, 200)
    end

    it "writes scanning progress to stderr" do
      expect { command.run }.to output(/Scanning 1\/1: 2023-01-05/).to_stderr
    end

    it "prints a report with the date folder" do
      expect { command.run }.to output(/2023-01-05/).to_stdout
    end

    it "shows suspect count" do
      expect { command.run }.to output(/1\s*<--/).to_stdout
    end

    it "includes dates with suspected non-originals section" do
      expect { command.run }.to output(/Dates with suspected non-originals/).to_stdout
    end

    it "prints totals" do
      expect { command.run }.to output(/Totals:/).to_stdout
    end

    context "when all files are originals" do
      before do
        dir = photos_dir / "2023-01-10"
        dir.mkpath
        make_jpeg("#{dir}/photo.jpg", 4000, 3000)
      end

      let(:args) { ["2023-01-10"] }

      it "prints all-OK message" do
        expect { command.run }.to output(/All files look like originals/).to_stdout
      end
    end

    context "when no matching folders exist" do
      let(:args) { ["122099"] }

      it "reports no matching folders" do
        expect { command.run }.to output(/No matching folders found/).to_stdout
      end
    end
  end
end
