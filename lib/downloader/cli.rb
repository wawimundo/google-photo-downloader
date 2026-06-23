module Downloader
  module CLI
    def self.load_config
      path = ENV["DOWNLOADER_CONFIG"]
      path ||= File.exist?("config/local.yml") ? "config/local.yml" : "config/default.yml"
      Config.load(path)
    end

    def self.run
      yield
    rescue API::AuthError => e
      $stderr.puts "Authentication error: #{e.message}"
      exit 1
    rescue API::Error => e
      $stderr.puts "API error: #{e.message}"
      exit 1
    end
  end
end
