RSpec.describe Downloader::Config do
  describe ".load" do
    it "returns a config where numeric accessors fall back to built-in defaults" do
      config = described_class.load
      expect(config.max_retries).to eq(5)
      expect(config.retry_base_delay).to eq(2)
      expect(config.download_concurrency).to eq(3)
      expect(config.chunk_size).to eq(8_388_608)
    end

    it "defaults preserve_filename? to true" do
      expect(described_class.load.preserve_filename?).to be(true)
    end

    context "with a YAML config file" do
      it "merges user string values over defaults" do
        yaml = YAML.dump({
          "google_api" => {
            "client_id"     => "my_client_id",
            "client_secret" => "my_secret",
            "token_file"    => "/custom/token.json",
          },
        })
        Tempfile.create(["config", ".yml"]) do |f|
          f.write(yaml)
          f.flush
          config = described_class.load(f.path)
          expect(config.client_id).to eq("my_client_id")
          expect(config.client_secret).to eq("my_secret")
        end
      end

      it "applies output path overrides" do
        yaml = YAML.dump({
          "google_api" => { "client_id" => "x", "client_secret" => "y", "token_file" => "/t.json" },
          "output"     => { "root" => "/custom/drive", "photos_root" => "/custom/photos" },
        })
        Tempfile.create(["config", ".yml"]) do |f|
          f.write(yaml)
          f.flush
          config = described_class.load(f.path)
          expect(config.output_root.to_s).to eq("/custom/drive")
          expect(config.photos_root.to_s).to eq("/custom/photos")
        end
      end
    end
  end

  describe "#validate!" do
    it "raises ConfigurationError when client_id is blank" do
      config = described_class.new({ "google_api" => { "client_id" => "", "client_secret" => "s" } })
      expect { config.validate! }.to raise_error(
        Downloader::Config::ConfigurationError, /client_id/
      )
    end

    it "raises ConfigurationError when client_secret is blank" do
      config = described_class.new({ "google_api" => { "client_id" => "id", "client_secret" => "" } })
      expect { config.validate! }.to raise_error(
        Downloader::Config::ConfigurationError, /client_secret/
      )
    end

    it "raises ConfigurationError when client_id is nil" do
      config = described_class.new({})
      expect { config.validate! }.to raise_error(Downloader::Config::ConfigurationError)
    end

    it "includes all validation errors in a single exception" do
      config = described_class.new({})
      expect { config.validate! }.to raise_error(Downloader::Config::ConfigurationError) do |e|
        expect(e.message).to include("client_id")
        expect(e.message).to include("client_secret")
      end
    end

    it "passes without raising when both credentials are present" do
      config = described_class.new({
        "google_api" => { "client_id" => "id", "client_secret" => "secret", "token_file" => "~/.t.json" },
      })
      expect { config.validate! }.not_to raise_error
    end
  end

  describe "#token_file" do
    it "expands a leading ~ to the HOME directory" do
      config = described_class.new({ "google_api" => { "token_file" => "~/.token.json" } })
      expect(config.token_file.to_s).to eq(File.join(ENV["HOME"], ".token.json"))
    end

    it "leaves absolute paths unchanged" do
      config = described_class.new({ "google_api" => { "token_file" => "/abs/path/token.json" } })
      expect(config.token_file.to_s).to eq("/abs/path/token.json")
    end

    it "returns a Pathname" do
      config = described_class.new({ "google_api" => { "token_file" => "/tmp/t.json" } })
      expect(config.token_file).to be_a(Pathname)
    end
  end

  describe "#preserve_filename?" do
    it "is true by default" do
      expect(described_class.new({}).preserve_filename?).to be(true)
    end

    it "is true when set to any non-false value" do
      config = described_class.new({ "output" => { "preserve_filename" => true } })
      expect(config.preserve_filename?).to be(true)
    end

    it "is false when explicitly set to false" do
      config = described_class.new({ "output" => { "preserve_filename" => false } })
      expect(config.preserve_filename?).to be(false)
    end
  end

  describe "#database_path" do
    it "returns a Pathname" do
      config = described_class.new({ "state" => { "database_path" => "/tmp/test.db" } })
      expect(config.database_path).to be_a(Pathname)
      expect(config.database_path.to_s).to eq("/tmp/test.db")
    end

    it "falls back to the default path when not configured" do
      config = described_class.new({})
      expect(config.database_path.to_s).to eq("./.google_downloader_state.db")
    end
  end

  describe "#download_concurrency" do
    it "defaults to 3" do
      expect(described_class.new({}).download_concurrency).to eq(3)
    end
  end

  describe "#chunk_size" do
    it "defaults to 8 MB" do
      expect(described_class.new({}).chunk_size).to eq(8_388_608)
    end
  end

  describe "#max_retries" do
    it "defaults to 5" do
      expect(described_class.new({}).max_retries).to eq(5)
    end
  end

  describe "#drive_output_dir" do
    it "returns a Pathname combining output root and drive_dir" do
      config = described_class.new({
        "output" => { "root" => "/data", "drive_dir" => "drive" },
      })
      expect(config.drive_output_dir).to be_a(Pathname)
    end
  end
end
