RSpec.describe Downloader::Commands::Fetch do
  include_context "with tmpdir"

  let(:config) { build_test_config(tmpdir) }
  let(:api)    { instance_double(Downloader::API::Client) }

  before { allow(Downloader::API::Client).to receive(:new).and_return(api) }

  describe "#run" do
    context "with no arguments" do
      subject(:command) { described_class.new([], config) }

      it "prints usage to stderr and exits" do
        expect { command.run }.to output(/Usage/).to_stderr.and raise_error(SystemExit)
      end
    end

    context "for a Photos item" do
      subject(:command) { described_class.new(["photo-abc"], config) }

      let(:photo_info) do
        {
          url:       "https://lh3.googleusercontent.com/abc",
          filename:  "sunset.jpg",
          mime_type: "image/jpeg",
          date:      "2024-06-01",
        }
      end

      before do
        allow(api).to receive(:download_info).with("photo-abc").and_return(photo_info)
      end

      it "prints a JSON blob with source: photos" do
        output = capture_stdout { command.run }
        parsed = JSON.parse(output)
        expect(parsed["source"]).to eq("photos")
        expect(parsed["id"]).to eq("photo-abc")
        expect(parsed["filename"]).to eq("sunset.jpg")
        expect(parsed["mime_type"]).to eq("image/jpeg")
        expect(parsed["date"]).to eq("2024-06-01")
        expect(parsed["url"]).to eq("https://lh3.googleusercontent.com/abc")
      end
    end

    context "when the item is not found in either API" do
      subject(:command) { described_class.new(["nonexistent-id"], config) }

      before do
        allow(api).to receive(:download_info).with("nonexistent-id").and_return(nil)
        allow(api).to receive(:get_drive_file).with("nonexistent-id").and_return(nil)
      end

      it "warns that the item was not found" do
        expect { command.run }.to output(/not found/i).to_stderr
      end
    end
  end
end

def capture_stdout
  old = $stdout
  $stdout = StringIO.new
  yield
  $stdout.string
ensure
  $stdout = old
end
