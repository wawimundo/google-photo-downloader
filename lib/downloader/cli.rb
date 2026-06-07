module Downloader
  module CLI
    def self.load_config
      path = ENV["DOWNLOADER_CONFIG"]
      path ||= File.exist?("config/local.yml") ? "config/local.yml" : "config/default.yml"
      Config.load(path)
    end
  end
end
