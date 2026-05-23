RSpec.describe Downloader::ChunkedDownloader do
  include_context "with tmpdir"

  let(:state)     { build_test_state(tmpdir) }
  let(:config)    { build_test_config(tmpdir, max_retries: 1, retry_base_delay: 0) }
  let(:downloader) { described_class.new(state, config, oauth_token: "test_token") }
  let(:download_url) { "https://example.com/photo.jpg" }
  let(:local_path)   { File.join(tmpdir, "photo.jpg") }
  let(:record) do
    state.mark_pending(
      file_id: "photo1", source: "photos",
      remote_name: "photo.jpg", local_path: local_path,
      total_bytes: 12
    )
  end

  before do
    allow(downloader).to receive(:format_progress)
    allow(downloader).to receive(:puts)
  end

  after { state.close }

  describe "#download" do
    context "on a successful HTTP response" do
      before do
        stub_request(:get, download_url)
          .to_return(status: 200, body: "file content!", headers: {})
      end

      it "returns true" do
        expect(downloader.download(download_url, local_path, record: record, source: "photos")).to be(true)
      end

      it "writes the response body to disk" do
        downloader.download(download_url, local_path, record: record, source: "photos")
        expect(File.read(local_path)).to eq("file content!")
      end

      it "marks the record as done in the state database" do
        downloader.download(download_url, local_path, record: record, source: "photos")
        db_record = state.get_by_id(file_id: "photo1", source: "photos")
        expect(db_record.status).to eq("done")
      end
    end

    context "when resuming a partial download" do
      let(:partial_content) { "abc" }
      let(:remainder)       { "defghi" }

      before do
        File.write(local_path, partial_content)
        stub_request(:get, download_url)
          .with(headers: { "Range" => "bytes=#{partial_content.bytesize}-" })
          .to_return(status: 206, body: remainder, headers: {})
      end

      it "appends to the existing file" do
        downloader.download(download_url, local_path, record: record, source: "photos", resume: true)
        expect(File.read(local_path)).to eq(partial_content + remainder)
      end

      it "sends a Range header starting at the existing file size" do
        downloader.download(download_url, local_path, record: record, source: "photos", resume: true)
        expect(WebMock).to have_requested(:get, download_url)
          .with(headers: { "Range" => "bytes=3-" })
      end
    end

    context "when resume: false" do
      before do
        File.write(local_path, "old content")
        stub_request(:get, download_url)
          .to_return(status: 200, body: "new content", headers: {})
      end

      it "overwrites the existing file without a Range header" do
        downloader.download(download_url, local_path, record: record, source: "photos", resume: false)
        expect(File.read(local_path)).to eq("new content")
        expect(WebMock).not_to have_requested(:get, download_url)
          .with(headers: { "Range" => anything })
      end
    end

    context "on a network timeout" do
      before do
        stub_request(:get, download_url).to_raise(Net::OpenTimeout)
      end

      it "returns false after exhausting retries" do
        result = downloader.download(download_url, local_path, record: record, source: "photos")
        expect(result).to be(false)
      end

      it "marks the record as failed" do
        allow(downloader).to receive(:warn)
        downloader.download(download_url, local_path, record: record, source: "photos")
        db_record = state.get_by_id(file_id: "photo1", source: "photos")
        expect(db_record.status).to eq("failed")
      end
    end

    context "on a redirect" do
      let(:redirect_url) { "https://storage.example.com/file.jpg" }

      before do
        stub_request(:get, download_url)
          .to_return(status: 302, headers: { "Location" => redirect_url })
        stub_request(:get, redirect_url)
          .to_return(status: 200, body: "redirected content")
      end

      it "follows the redirect and writes the body" do
        downloader.download(download_url, local_path, record: record, source: "photos")
        expect(File.read(local_path)).to eq("redirected content")
      end
    end
  end

  describe "format_size (via public interface)" do
    it "formats bytes under 1 KB" do
      expect(downloader.send(:format_size, 512)).to eq("512 B")
    end

    it "formats kilobytes" do
      expect(downloader.send(:format_size, 1024)).to eq("1.0 KB")
    end

    it "formats megabytes" do
      expect(downloader.send(:format_size, 1_048_576)).to eq("1.0 MB")
    end

    it "formats gigabytes" do
      expect(downloader.send(:format_size, 1_073_741_824)).to eq("1.0 GB")
    end

    it "returns ' B' for nil (falsy guard triggers early return)" do
      expect(downloader.send(:format_size, nil)).to eq(" B")
    end
  end
end
