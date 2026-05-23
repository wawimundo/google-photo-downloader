require "yaml"
require "pathname"

module Downloader
  class Config
    DEFAULTS = {
      "google_api" => {
        "client_id" => "",
        "client_secret" => "",
        "token_file" => "~/.google_downloader_token.json",
      },
      "output" => {
        "root" => "./downloaded_data",
        "photos_root" => "./downloaded_photos",
        "drive_dir" => "drive",
        "preserve_filename" => true,
      },
      "download" => {
        "max_retries" => 5,
        "retry_base_delay" => 2,
        "download_concurrency" => 3,
        "chunk_size" => 8_388_608,
      },
      "state" => {
        "database_path" => "./.google_downloader_state.db",
      },
    }.freeze

    attr_reader :raw

    def self.load(path = nil)
      defaults = DEFAULTS.dup
      user = path ? YAML.safe_load_file(path, aliases: true) || {} : {}
      merged = deep_merge(defaults, user)
      new(merged)
    end

    def initialize(hash)
      @raw = hash
    end

    def api_credentials
      raw.fetch("google_api", {})
    end

    def client_id
      api_credentials["client_id"]
    end

    def client_secret
      api_credentials["client_secret"]
    end

    def token_file
      expand_path(api_credentials["token_file"])
    end

    def output_root
      expand_path(raw.dig("output", "root") || "./downloaded_data")
    end

    def photos_root
      expand_path(raw.dig("output", "photos_root") || "./downloaded_photos")
    end

    def drive_output_dir
      output_root / raw.dig("output", "drive_dir") || "drive"
    end

    def preserve_filename?
      raw.dig("output", "preserve_filename") != false
    end

    def max_retries
      (raw.dig("download", "max_retries") || 5).to_i
    end

    def retry_base_delay
      (raw.dig("download", "retry_base_delay") || 2).to_i
    end

    def download_concurrency
      (raw.dig("download", "download_concurrency") || 3).to_i
    end

    def chunk_size
      (raw.dig("download", "chunk_size") || 8_388_608).to_i
    end

    def database_path
      expand_path(raw.dig("state", "database_path") || "./.google_downloader_state.db")
    end

    def validate!
      errors = []
      errors << "google_api.client_id is required" if client_id.to_s.strip.empty?
      errors << "google_api.client_secret is required" if client_secret.to_s.strip.empty?
      raise ConfigurationError, errors.join("; ") unless errors.empty?
    end

    class ConfigurationError < StandardError; end

    class << self
      private

      def deep_merge(defaults, user)
        defaults.each_with_object(user.dup) do |(key, default_val), result|
          if result.key?(key) && default_val.is_a?(Hash) && result[key].is_a?(Hash)
            result[key] = deep_merge(default_val, result[key])
          elsif user_value?(result[key])
            result[key] = default_val
          end
        end
      end

      def user_value?(val)
        return false if val.nil?
        return val.empty? if val.is_a?(String)
        true
      end
    end

    private

    def expand_path(path)
      return Pathname.new(path) unless path.start_with?("~")
      Pathname.new(ENV["HOME"]) / path[2..-1]
    end
  end
end
