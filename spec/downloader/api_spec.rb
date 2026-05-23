RSpec.describe Downloader::API::Client do
  include_context "with tmpdir"

  let(:config) { build_test_config(tmpdir) }
  let(:client) { described_class.new(config) }

  # Helpers that write a scoped token file and return the path.
  def write_token_file(scope, data = {})
    digest  = Digest::MD5.hexdigest(scope)
    path    = File.join(tmpdir, "token_#{digest}.json")
    payload = {
      "access_token"  => "access_tok",
      "refresh_token" => "refresh_tok",
      "expires_at"    => (Time.now.to_i + 3600),
    }.merge(data)
    File.write(path, payload.to_json)
    path
  end

  before do
    # Write scoped token files so load_token finds them.
    write_token_file(Downloader::API::PHOTOS_SCOPE)
    write_token_file(Downloader::API::DRIVE_SCOPE)
  end

  describe "#create_picker_session" do
    it "POSTs to /sessions and returns parsed JSON" do
      stub_request(:post, "https://photospicker.googleapis.com/v1/sessions")
        .to_return(status: 200, body: { "id" => "sess1", "pickerUri" => "https://photos.google.com/picker?s=sess1" }.to_json)

      result = client.create_picker_session
      expect(result["id"]).to eq("sess1")
      expect(result["pickerUri"]).to include("sess1")
    end

    it "raises API::Error on HTTP error" do
      stub_request(:post, "https://photospicker.googleapis.com/v1/sessions")
        .to_return(status: 401, body: "Unauthorized")

      expect { client.create_picker_session }.to raise_error(Downloader::API::Error)
    end
  end

  describe "#get_picker_session" do
    it "GETs the session by ID and returns parsed JSON" do
      stub_request(:get, "https://photospicker.googleapis.com/v1/sessions/my-session")
        .to_return(status: 200, body: { "id" => "my-session", "mediaItemsSet" => true }.to_json)

      result = client.get_picker_session("my-session")
      expect(result["mediaItemsSet"]).to be(true)
    end
  end

  describe "#delete_picker_session" do
    it "DELETEs the session and returns the body" do
      stub_request(:delete, "https://photospicker.googleapis.com/v1/sessions/sess1")
        .to_return(status: 204, body: "")

      expect { client.delete_picker_session("sess1") }.not_to raise_error
    end

    it "raises API::Error on HTTP error" do
      stub_request(:delete, "https://photospicker.googleapis.com/v1/sessions/bad")
        .to_return(status: 400, body: "Bad Request")

      expect { client.delete_picker_session("bad") }.to raise_error(Downloader::API::Error)
    end
  end

  describe "#list_picker_items" do
    it "GETs media items for the session and returns parsed JSON" do
      stub_request(:get, /photospicker\.googleapis\.com.*mediaItems/)
        .to_return(status: 200, body: { "mediaItems" => [{ "id" => "item1" }] }.to_json)

      result = client.list_picker_items("sess1")
      expect(result["mediaItems"].first["id"]).to eq("item1")
    end

    it "includes pageToken in the request when provided" do
      stub_request(:get, /photospicker\.googleapis\.com.*pageToken=tok123/)
        .to_return(status: 200, body: { "mediaItems" => [] }.to_json)

      client.list_picker_items("sess1", page_token: "tok123")
      expect(WebMock).to have_requested(:get, /pageToken=tok123/)
    end
  end

  describe "#get_picker_item" do
    it "GETs a single media item by ID" do
      stub_request(:get, "https://photospicker.googleapis.com/v1/mediaItems/photo-id-1")
        .to_return(status: 200, body: {
          "id" => "photo-id-1",
          "createTime" => "2024-06-01T12:00:00Z",
          "mediaFile"  => { "baseUrl" => "https://lh3.googleusercontent.com/img", "filename" => "img.jpg", "mimeType" => "image/jpeg" },
        }.to_json)

      result = client.get_picker_item("photo-id-1")
      expect(result["id"]).to eq("photo-id-1")
    end
  end

  describe "#download_info" do
    it "returns a hash with url, filename, mime_type, and date for a photo item" do
      stub_request(:get, "https://photospicker.googleapis.com/v1/mediaItems/photo1")
        .to_return(status: 200, body: {
          "id"         => "photo1",
          "createTime" => "2024-03-15T10:00:00Z",
          "mediaFile"  => { "baseUrl" => "https://lh3.googleusercontent.com/abc", "filename" => "beach.jpg", "mimeType" => "image/jpeg" },
        }.to_json)

      info = client.download_info("photo1")
      expect(info[:url]).to eq("https://lh3.googleusercontent.com/abc=d")
      expect(info[:filename]).to eq("beach.jpg")
      expect(info[:mime_type]).to eq("image/jpeg")
      expect(info[:date]).to eq("2024-03-15")
    end

    it "returns nil when the item cannot be found" do
      stub_request(:get, "https://photospicker.googleapis.com/v1/mediaItems/gone")
        .to_return(status: 404, body: "Not Found")

      result = client.download_info("gone")
      expect(result).to be_nil
    end
  end

  describe "#list_drive" do
    it "GETs files and returns parsed JSON" do
      stub_request(:get, /www\.googleapis\.com.*drive.*files/)
        .to_return(status: 200, body: {
          "files" => [{ "id" => "drv1", "name" => "report.pdf" }],
        }.to_json)

      result = client.list_drive
      expect(result["files"].first["id"]).to eq("drv1")
    end
  end

  describe "#get_drive_file" do
    it "GETs Drive file metadata and returns parsed JSON" do
      stub_request(:get, /www\.googleapis\.com.*drive.*files\/drive-file-1/)
        .to_return(status: 200, body: {
          "id" => "drive-file-1", "name" => "video.mp4", "mimeType" => "video/mp4", "size" => "10485760",
        }.to_json)

      result = client.get_drive_file("drive-file-1")
      expect(result["name"]).to eq("video.mp4")
    end

    it "raises API::Error on a 404 (Drive errors are not silenced by get_drive_file)" do
      stub_request(:get, /www\.googleapis\.com.*drive.*files\/missing/)
        .to_return(status: 404, body: "Not Found")

      expect { client.get_drive_file("missing") }.to raise_error(Downloader::API::Error)
    end
  end

  describe "#download_url" do
    it "builds the alt=media Drive download URL" do
      stub_request(:get, /www\.googleapis\.com.*drive.*files\/drv2/)
        .to_return(status: 200, body: {
          "id" => "drv2", "name" => "data.zip", "mimeType" => "application/zip", "size" => "2048",
        }.to_json)

      info = client.download_url("drv2")
      expect(info[:url]).to include("drv2")
      expect(info[:url]).to include("alt=media")
      expect(info[:filename]).to eq("data.zip")
      expect(info[:size]).to eq(2048)
    end
  end

  describe "#token_file_path (internal)" do
    it "generates a unique filename based on MD5 of the scope" do
      digest = Digest::MD5.hexdigest(Downloader::API::PHOTOS_SCOPE)
      expected = Pathname.new(File.expand_path(config.token_file.to_s)).parent / "token_#{digest}.json"
      expect(client.send(:token_file_path, Downloader::API::PHOTOS_SCOPE)).to eq(expected)
    end

    it "produces different paths for different scopes" do
      photos_path = client.send(:token_file_path, Downloader::API::PHOTOS_SCOPE)
      drive_path  = client.send(:token_file_path, Downloader::API::DRIVE_SCOPE)
      expect(photos_path).not_to eq(drive_path)
    end
  end

  describe "network error handling" do
    it "raises API::Error on SocketError" do
      stub_request(:get, /photospicker\.googleapis\.com.*mediaItems\/netfail/)
        .to_raise(SocketError.new("getaddrinfo: Name or service not known"))

      expect { client.get_picker_item("netfail") }.to raise_error(Downloader::API::Error, /Network error/)
    end
  end
end
