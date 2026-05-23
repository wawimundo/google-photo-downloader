require "tmpdir"
require "tempfile"
require "pathname"
require "json"
require "yaml"
require "fileutils"

$LOAD_PATH.unshift File.join(__dir__, "..", "lib")
require "downloader"

require "webmock/rspec"
WebMock.disable_net_connect!

RSpec.configure do |config|
  config.expect_with :rspec do |c|
    c.syntax = :expect
  end

  config.mock_with :rspec do |mocks|
    mocks.verify_doubled_constant_names = true
  end

  config.shared_context_metadata_behavior = :apply_to_host_groups
end

# Shared context providing a temp directory cleaned up after each example.
RSpec.shared_context "with tmpdir" do
  let(:tmpdir) { Dir.mktmpdir }
  after { FileUtils.rm_rf(tmpdir) }
end

# Build a Config double backed by real temp files for token and database.
def build_test_config(tmpdir, overrides = {})
  token_data = {
    "access_token" => "test_access_token",
    "refresh_token" => "test_refresh_token",
    "expires_at" => (Time.now.to_i + 3600),
  }
  token_file = File.join(tmpdir, "token.json")
  File.write(token_file, token_data.to_json)

  db_path    = Pathname.new(File.join(tmpdir, "test.db"))
  photos_dir = Pathname.new(File.join(tmpdir, "photos"))
  drive_dir  = Pathname.new(File.join(tmpdir, "drive"))

  instance_double(
    Downloader::Config,
    client_id:             overrides.fetch(:client_id, "test_client_id"),
    client_secret:         overrides.fetch(:client_secret, "test_client_secret"),
    token_file:            Pathname.new(token_file),
    photos_root:           photos_dir,
    output_root:           drive_dir,
    preserve_filename?:    overrides.fetch(:preserve_filename, true),
    max_retries:           overrides.fetch(:max_retries, 1),
    retry_base_delay:      overrides.fetch(:retry_base_delay, 0),
    download_concurrency:  overrides.fetch(:download_concurrency, 1),
    chunk_size:            overrides.fetch(:chunk_size, 1024),
    database_path:         db_path,
  )
end

# Build a real State object backed by a temp SQLite database.
def build_test_state(tmpdir)
  db_path = Pathname.new(File.join(tmpdir, "test.db"))
  state = Downloader::State.new(db_path)
  state.ensure_schema!
  state
end
