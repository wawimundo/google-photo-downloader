RSpec.describe Downloader::Commands::Auth do
  include_context "with tmpdir"

  let(:token_file) { File.join(tmpdir, "token.json") }
  let(:config) do
    instance_double(
      Downloader::Config,
      client_id:     "my_client_id",
      client_secret: "my_client_secret",
      token_file:    Pathname.new(token_file),
    )
  end

  subject(:auth) { described_class.new([], config) }

  describe "#build_auth_url (private)" do
    let(:redirect_uri) { "http://localhost:9000" }
    let(:url) { auth.send(:build_auth_url, redirect_uri) }

    it "starts with the Google OAuth v2 auth endpoint" do
      expect(url).to start_with("https://accounts.google.com/o/oauth2/v2/auth")
    end

    it "includes the client_id" do
      expect(url).to include(CGI.escape("my_client_id"))
    end

    it "includes both Photos and Drive scopes" do
      expect(url).to include(CGI.escape(Downloader::Commands::Auth::PHOTOS_SCOPE))
      expect(url).to include(CGI.escape(Downloader::Commands::Auth::DRIVE_SCOPE))
    end

    it "requests offline access" do
      expect(url).to include("access_type=offline")
    end

    it "forces a consent prompt" do
      expect(url).to include("prompt=consent")
    end

    it "includes the redirect_uri" do
      expect(url).to include(CGI.escape(redirect_uri))
    end
  end

  describe "#extract_code (private)" do
    it "extracts the code from a full redirect URL" do
      raw = "http://localhost:9000/?code=4%2F0AXJ&scope=https%3A%2F%2Fwww.googleapis.com"
      code = auth.send(:extract_code, raw)
      expect(code).to eq("4/0AXJ")
    end

    it "returns the raw value when no code= query param is present" do
      raw = "my_raw_auth_code_here"
      expect(auth.send(:extract_code, raw)).to eq("my_raw_auth_code_here")
    end
  end

  describe "#save_tokens (private)" do
    it "writes a JSON token file containing the token fields and credentials" do
      token = {
        "access_token"  => "tok",
        "refresh_token" => "ref",
        "expires_in"    => 3600,
      }
      auth.send(:save_tokens, token)

      saved = JSON.parse(File.read(token_file))
      expect(saved["access_token"]).to eq("tok")
      expect(saved["refresh_token"]).to eq("ref")
      expect(saved["client_id"]).to eq("my_client_id")
      expect(saved["client_secret"]).to eq("my_client_secret")
      expect(saved["expires_at"]).to be_a(Integer)
    end

    it "computes expires_at as roughly now + expires_in" do
      before_write = Time.now.to_i
      auth.send(:save_tokens, { "access_token" => "t", "expires_in" => 3600 })
      after_write  = Time.now.to_i

      saved = JSON.parse(File.read(token_file))
      expect(saved["expires_at"]).to be_between(before_write + 3600, after_write + 3600)
    end
  end

  describe "#exchange_code (private)" do
    it "POSTs to the token endpoint and returns parsed JSON" do
      stub_request(:post, "https://oauth2.googleapis.com/token")
        .to_return(
          status: 200,
          body:   { "access_token" => "new_tok", "refresh_token" => "ref", "expires_in" => 3600 }.to_json,
          headers: { "Content-Type" => "application/json" },
        )

      result = auth.send(:exchange_code, "auth_code", "http://localhost:9000")
      expect(result["access_token"]).to eq("new_tok")
    end

    it "warns and returns nil on non-200 status" do
      stub_request(:post, "https://oauth2.googleapis.com/token")
        .to_return(status: 400, body: "Bad Request")

      allow(auth).to receive(:warn)
      result = auth.send(:exchange_code, "bad_code", "http://localhost:9000")
      expect(result).to be_nil
    end
  end
end
