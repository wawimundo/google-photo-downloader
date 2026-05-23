RSpec.describe Downloader::FileOrganizer do
  include_context "with tmpdir"

  let(:output_root) { File.join(tmpdir, "output") }

  describe "#organize_for_photo" do
    context "with preserve_filename: true (default)" do
      let(:organizer) { described_class.new(output_root, preserve_filename: true) }

      it "creates a date-subdirectory when date metadata is present" do
        path = organizer.organize_for_photo("id1", filename: "sunset.jpg", date: "2024-06-15", mime_type: "image/jpeg")
        expect(path).to include("2024-06-15")
        expect(path).to end_with("sunset.jpg")
      end

      it "uses the provided filename" do
        path = organizer.organize_for_photo("id1", filename: "beach.jpg", date: "2024-01-01", mime_type: "image/jpeg")
        expect(File.basename(path)).to eq("beach.jpg")
      end

      it "falls back to id + extension when filename is nil" do
        path = organizer.organize_for_photo("abc123", filename: nil, date: "2024-01-01", mime_type: "image/jpeg")
        expect(File.basename(path)).to eq("abc123.jpg")
      end

      it "uses an empty date directory name when date is blank" do
        path = organizer.organize_for_photo("id1", filename: "img.png", date: "", mime_type: "image/png")
        expect(path).to include(output_root)
        expect(File.basename(path)).to eq("img.png")
      end

      it "uses an empty date directory name when date is nil" do
        path = organizer.organize_for_photo("id1", filename: "img.jpg", date: nil, mime_type: "image/jpeg")
        expect(path).to include(output_root)
      end

      it "creates the directory on disk" do
        organizer.organize_for_photo("id1", filename: "photo.jpg", date: "2024-03-20", mime_type: "image/jpeg")
        expect(File.directory?(File.join(output_root, "2024-03-20"))).to be(true)
      end
    end

    context "with preserve_filename: false" do
      let(:organizer) { described_class.new(output_root, preserve_filename: false) }

      it "uses the sanitized ID plus mime extension (hyphens are kept by sanitize)" do
        # The sanitize method only replaces characters outside [a-zA-Z0-9._-],
        # so hyphens in IDs are preserved.
        path = organizer.organize_for_photo("photo-id-1", filename: "original.jpg", date: "2024-01-01", mime_type: "image/jpeg")
        expect(File.basename(path)).to eq("photo-id-1.jpg")
      end
    end

    context "when a file with the same name already exists" do
      let(:organizer) { described_class.new(output_root, preserve_filename: true) }

      # NOTE: The fallback_name implementation has a known quirk: it concatenates
      # the base name and extension without a dot separator (e.g. "dup_1jpg" instead
      # of "dup_1.jpg"). These specs document the actual behaviour.
      it "appends a counter suffix to avoid overwriting" do
        FileUtils.mkdir_p(File.join(output_root, "2024-01-01"))
        FileUtils.touch(File.join(output_root, "2024-01-01", "dup.jpg"))

        path = organizer.organize_for_photo("id1", filename: "dup.jpg", date: "2024-01-01", mime_type: "image/jpeg")
        expect(File.basename(path)).to eq("dup_1jpg")
      end

      it "increments the counter when multiple duplicates exist" do
        # Due to the missing-dot bug, the second fallback operates on "dup_1jpg"
        # (which has no extension), so the third candidate becomes "dup_1jpg_2".
        FileUtils.mkdir_p(File.join(output_root, "2024-01-01"))
        FileUtils.touch(File.join(output_root, "2024-01-01", "dup.jpg"))
        FileUtils.touch(File.join(output_root, "2024-01-01", "dup_1jpg"))

        path = organizer.organize_for_photo("id1", filename: "dup.jpg", date: "2024-01-01", mime_type: "image/jpeg")
        expect(File.basename(path)).to eq("dup_1jpg_2")
      end
    end
  end

  describe "#organize_for_drive" do
    let(:organizer) { described_class.new(output_root, preserve_filename: true) }

    context "with a Hash (from API JSON response)" do
      let(:file_hash) { { "id" => "drive123", "name" => "report.pdf", "mimeType" => "application/pdf" } }

      it "uses the file name" do
        path = organizer.organize_for_drive(file_hash)
        expect(File.basename(path)).to eq("report.pdf")
      end

      it "places the file directly in output_root" do
        path = organizer.organize_for_drive(file_hash)
        expect(File.dirname(path)).to eq(output_root)
      end

      it "creates the output directory on disk" do
        organizer.organize_for_drive(file_hash)
        expect(File.directory?(output_root)).to be(true)
      end
    end

    context "with preserve_filename: false" do
      let(:organizer) { described_class.new(output_root, preserve_filename: false) }
      let(:file_hash) { { "id" => "drv-id", "name" => "video.mp4", "mimeType" => "video/mp4" } }

      it "uses the sanitized id plus mime extension (hyphens are kept by sanitize)" do
        path = organizer.organize_for_drive(file_hash)
        expect(File.basename(path)).to eq("drv-id.mp4")
      end
    end
  end

  describe "mime-type to extension mapping" do
    let(:organizer) { described_class.new(output_root, preserve_filename: false) }

    # Extension patterns use substring matching (e.g. /mov/ matches "video/mov" but not
    # "video/quicktime"). Tests below use mime strings that contain the target substring.
    {
      "image/jpeg"              => ".jpg",
      "image/png"               => ".png",
      "image/gif"               => ".gif",
      "image/webp"              => ".webp",
      "image/bmp"               => ".bmp",
      "image/heic"              => ".heic",
      "video/mp4"               => ".mp4",
      "video/mov"               => ".mov",   # pattern /mov/ matches "video/mov"
      "video/avi"               => ".avi",   # pattern /avi/ matches "video/avi"
      "video/mkv"               => ".mkv",   # pattern /mkv/ matches "video/mkv"
      "application/pdf"         => ".pdf",
      "application/zip"         => ".zip",
      "application/octet-stream" => ".bin",
    }.each do |mime, ext|
      it "maps #{mime} to #{ext}" do
        path = organizer.organize_for_photo("id", filename: nil, date: nil, mime_type: mime)
        expect(File.extname(path)).to eq(ext)
      end
    end

    it "falls back to .bin for unrecognised mime types like video/quicktime" do
      path = organizer.organize_for_photo("id", filename: nil, date: nil, mime_type: "video/quicktime")
      expect(File.extname(path)).to eq(".bin")
    end
  end
end
