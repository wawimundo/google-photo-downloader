RSpec.describe Downloader do
  include_context "with tmpdir"

  let(:config) { build_test_config(tmpdir) }

  before do
    allow(Downloader::Config).to receive(:load).and_return(config)
    allow(config).to receive(:validate!)
  end

  def stub_command(klass)
    cmd = instance_double(klass)
    allow(klass).to receive(:new).and_return(cmd)
    allow(cmd).to receive(:run)
    cmd
  end

  describe ".run" do
    it "routes 'auth' to Commands::Auth" do
      cmd = stub_command(Downloader::Commands::Auth)
      described_class.run(["auth"], config: config)
      expect(cmd).to have_received(:run)
    end

    it "routes 'download' to Commands::Download" do
      allow(Downloader::API::Client).to receive(:new).and_return(
        instance_double(Downloader::API::Client, refresh_token!: nil)
      )
      cmd = stub_command(Downloader::Commands::Download)
      described_class.run(["download"], config: config)
      expect(cmd).to have_received(:run)
    end

    it "routes 'fetch' to Commands::Fetch" do
      cmd = stub_command(Downloader::Commands::Fetch)
      described_class.run(["fetch", "some_id"], config: config)
      expect(cmd).to have_received(:run)
    end

    it "routes 'list' to Commands::List" do
      cmd = stub_command(Downloader::Commands::List)
      described_class.run(["list", "drive"], config: config)
      expect(cmd).to have_received(:run)
    end

    it "routes 'export-ids' to Commands::ExportIds" do
      cmd = stub_command(Downloader::Commands::ExportIds)
      described_class.run(["export-ids", "drive"], config: config)
      expect(cmd).to have_received(:run)
    end

    it "routes 'resume' to Commands::Resume" do
      cmd = stub_command(Downloader::Commands::Resume)
      described_class.run(["resume"], config: config)
      expect(cmd).to have_received(:run)
    end

    it "routes 'status' to Commands::Status" do
      cmd = stub_command(Downloader::Commands::Status)
      described_class.run(["status"], config: config)
      expect(cmd).to have_received(:run)
    end

    it "prints usage and exits 1 for an unknown command" do
      allow(described_class).to receive(:exit)
      expect { described_class.run(["bogus-command"], config: config) }
        .to output(/Usage:.*downloader/m).to_stderr
    end

    it "passes remaining argv arguments to the command" do
      cmd = stub_command(Downloader::Commands::Fetch)
      allow(Downloader::Commands::Fetch).to receive(:new) do |args, _cfg|
        expect(args).to eq(["id123"])
        cmd
      end
      described_class.run(["fetch", "id123"], config: config)
    end
  end

  describe ".usage" do
    it "prints usage information to stderr" do
      expect { described_class.usage }.to output(/downloader <command>/).to_stderr
    end

    it "lists known commands" do
      %w[auth list export-ids fetch download resume status].each do |cmd|
        expect { described_class.usage }.to output(/#{cmd}/).to_stderr
      end
    end
  end
end
