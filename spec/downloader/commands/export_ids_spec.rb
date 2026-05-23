RSpec.describe Downloader::Commands::ExportIds do
  include_context "with tmpdir"

  let(:config) { build_test_config(tmpdir) }
  let(:api)    { instance_double(Downloader::API::Client) }

  before { allow(Downloader::API::Client).to receive(:new).and_return(api) }

  describe "parse_source (private)" do
    it "returns :photos when 'photos' is the first argument" do
      cmd = described_class.new(["photos"], config)
      expect(cmd.send(:parse_source)).to eq(:photos)
    end

    it "returns :drive when 'drive' is the first argument" do
      cmd = described_class.new(["drive"], config)
      expect(cmd.send(:parse_source)).to eq(:drive)
    end

    it "defaults to :drive when no source is given" do
      cmd = described_class.new([], config)
      expect(cmd.send(:parse_source)).to eq(:drive)
    end

    it "raises ArgumentError for an unknown source" do
      cmd = described_class.new(["podcasts"], config)
      expect { cmd.send(:parse_source) }.to raise_error(ArgumentError, /podcasts/)
    end
  end

  describe "parse_output_path (private)" do
    it "returns the explicit path when provided" do
      cmd = described_class.new([], config)
      expect(cmd.send(:parse_output_path, :photos, "/tmp/out.txt")).to eq("/tmp/out.txt")
    end

    it "defaults to 'photos_ids.txt' for photos" do
      cmd = described_class.new([], config)
      expect(cmd.send(:parse_output_path, :photos, nil)).to eq("photos_ids.txt")
    end

    it "defaults to 'drive_ids.txt' for drive" do
      cmd = described_class.new([], config)
      expect(cmd.send(:parse_output_path, :drive, nil)).to eq("drive_ids.txt")
    end
  end

  describe "#run for drive" do
    let(:output_path) { File.join(tmpdir, "drive_ids.txt") }

    let(:drive_page1) do
      {
        "files"         => [{ "id" => "drv-1" }, { "id" => "drv-2" }],
        "nextPageToken" => "tok2",
      }
    end
    let(:drive_page2) do
      {
        "files"         => [{ "id" => "drv-3" }],
        "nextPageToken" => nil,
      }
    end

    before do
      allow(api).to receive(:list_drive).with(page_size: 100, page_token: nil).and_return(drive_page1)
      allow(api).to receive(:list_drive).with(page_size: 100, page_token: "tok2").and_return(drive_page2)
    end

    subject(:command) { described_class.new(["drive", "--output", output_path], config) }

    it "writes all IDs (paginated) to the output file" do
      command.run
      ids = File.readlines(output_path, chomp: true)
      expect(ids).to eq(["drv-1", "drv-2", "drv-3"])
    end

    it "prints confirmation with the count" do
      expect { command.run }.to output(/3 Drive ID/).to_stdout
    end
  end

  describe "#run for photos" do
    let(:output_path) { File.join(tmpdir, "photos_ids.txt") }
    let(:session_id)  { "picker-session-42" }

    before do
      allow(api).to receive(:create_picker_session).and_return({
        "id"        => session_id,
        "pickerUri" => "https://photos.google.com/picker?session=42",
      })
      allow(api).to receive(:get_picker_session).with(session_id).and_return({
        "id"            => session_id,
        "mediaItemsSet" => true,
      })
      allow(api).to receive(:list_picker_items).with(session_id, page_size: 100, page_token: nil).and_return({
        "mediaItems"    => [{ "id" => "ph-1" }, { "id" => "ph-2" }],
        "nextPageToken" => nil,
      })
      allow_any_instance_of(described_class).to receive(:wait_for_picker)
      allow_any_instance_of(described_class).to receive(:system)
    end

    context "without --keep-session" do
      subject(:command) { described_class.new(["photos", "--output", output_path], config) }

      it "writes photo IDs to the output file" do
        command.run
        ids = File.readlines(output_path, chomp: true)
        expect(ids).to eq(["ph-1", "ph-2"])
      end

      it "writes the session ID to a .session sidecar file (no keep: prefix)" do
        command.run
        session_content = File.read("#{output_path}.session")
        expect(session_content).to eq(session_id)
      end

      it "prints confirmation" do
        expect { command.run }.to output(/2 Photos ID/).to_stdout
      end
    end

    context "with --keep-session" do
      subject(:command) { described_class.new(["photos", "--keep-session", "--output", output_path], config) }

      it "prefixes the session sidecar with 'keep:'" do
        command.run
        session_content = File.read("#{output_path}.session")
        expect(session_content).to eq("keep:#{session_id}")
      end

      it "prints a note about manual cleanup" do
        expect { command.run }.to output(/keep-session/).to_stdout
      end
    end
  end

  describe "unknown flag warning" do
    before do
      allow(api).to receive(:list_drive).and_return({ "files" => [], "nextPageToken" => nil })
    end

    it "warns about unrecognised leading flags that appear before the source" do
      # The flag-warning loop runs before parse_source, so an unknown flag
      # must precede the source argument to be caught.
      cmd = described_class.new(["--unknown-flag", "drive"], config)
      expect { cmd.run }.to output(/unknown flag.*--unknown-flag/i).to_stderr
    end
  end
end
