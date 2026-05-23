RSpec.describe Downloader::Commands::List do
  include_context "with tmpdir"

  let(:config) { build_test_config(tmpdir) }
  let(:api)    { instance_double(Downloader::API::Client) }

  before { allow(Downloader::API::Client).to receive(:new).and_return(api) }

  describe "#run" do
    context "with unknown source" do
      subject(:command) { described_class.new(["podcasts"], config) }

      it "raises ArgumentError" do
        expect { command.run }.to raise_error(ArgumentError, /podcasts/)
      end
    end

    context "for drive" do
      subject(:command) { described_class.new(["drive"], config) }

      let(:page1) do
        {
          "files"         => [
            { "id" => "drv1", "name" => "report.pdf",  "size" => "1024" },
            { "id" => "drv2", "name" => "archive.zip", "size" => "2048000" },
          ],
          "nextPageToken" => nil,
        }
      end

      before do
        allow(api).to receive(:list_drive).with(page_size: 10, page_token: nil).and_return(page1)
      end

      it "prints each Drive file id and name" do
        output = nil
        expect { output = capture_list_output { command.run } }.not_to raise_error
        expect(output).to match(/drv1/)
        expect(output).to match(/report\.pdf/)
        expect(output).to match(/drv2/)
        expect(output).to match(/archive\.zip/)
      end

      it "prints the total count" do
        expect { described_class.new(["drive"], config).run }.to output(/Total: 2/).to_stdout
      end
    end

    context "for drive with pagination" do
      subject(:command) { described_class.new(["drive"], config) }

      before do
        allow(api).to receive(:list_drive).with(page_size: 10, page_token: nil).and_return({
          "files"         => [{ "id" => "drv1", "name" => "f1.pdf", "size" => "0" }],
          "nextPageToken" => "token2",
        })
        allow(api).to receive(:list_drive).with(page_size: 10, page_token: "token2").and_return({
          "files"         => [{ "id" => "drv2", "name" => "f2.pdf", "size" => "0" }],
          "nextPageToken" => nil,
        })
      end

      it "iterates through all pages and counts all items" do
        expect { described_class.new(["drive"], config).run }.to output(/Total: 2/).to_stdout
      end
    end

    context "for drive when API returns no files" do
      subject(:command) { described_class.new(["drive"], config) }

      before do
        allow(api).to receive(:list_drive).with(page_size: 10, page_token: nil).and_return({
          "files" => [], "nextPageToken" => nil,
        })
      end

      it "prints nothing (no total line)" do
        expect { described_class.new(["drive"], config).run }.not_to output(/Total:/).to_stdout
      end
    end

    context "for drive when API raises an error" do
      subject(:command) { described_class.new(["drive"], config) }

      before do
        allow(api).to receive(:list_drive).and_raise(Downloader::API::Error, "network error")
      end

      it "prints the error to stderr" do
        expect { command.run }.to output(/network error/).to_stderr
      end
    end

    context "for photos" do
      subject(:command) { described_class.new(["photos"], config) }
      let(:session_id) { "picker-sess-99" }

      before do
        allow(api).to receive(:create_picker_session).and_return({
          "id"        => session_id,
          "pickerUri" => "https://photos.google.com/picker?s=99",
        })
        allow(api).to receive(:get_picker_session).with(session_id).and_return({
          "mediaItemsSet" => true,
        })
        allow(api).to receive(:list_picker_items).with(session_id, page_size: 10, page_token: nil).and_return({
          "mediaItems" => [
            {
              "id"         => "photo-1",
              "createTime" => "2024-05-01T10:00:00Z",
              "type"       => "PHOTO",
              "mediaFile"  => { "filename" => "flower.jpg" },
            },
          ],
          "nextPageToken" => nil,
        })
        allow(api).to receive(:delete_picker_session).with(session_id)
        allow_any_instance_of(described_class).to receive(:wait_for_selection)
        allow_any_instance_of(described_class).to receive(:system)
      end

      it "creates a picker session" do
        command.run
        expect(api).to have_received(:create_picker_session)
      end

      it "prints the item filename" do
        expect { command.run }.to output(/flower\.jpg/).to_stdout
      end

      it "deletes the picker session after listing" do
        command.run
        expect(api).to have_received(:delete_picker_session).with(session_id)
      end
    end
  end
end

def capture_list_output
  old = $stdout
  $stdout = StringIO.new
  yield
  $stdout.string
ensure
  $stdout = old
end
