require_relative "config"
require_relative "state"
require_relative "downloader/cli"
require_relative "downloader/api"
require_relative "downloader/chunked_downloader"
require_relative "downloader/file_organizer"
require_relative "downloader/commands/auth"
require_relative "downloader/commands/download"
require_relative "downloader/commands/fetch"
require_relative "downloader/commands/list"
require_relative "downloader/commands/export_ids"
require_relative "downloader/commands/resume"
require_relative "downloader/commands/status"
require_relative "downloader/commands/verify_photos"

module Downloader
  class Error < StandardError; end

  def self.run(argv = ARGV, config: nil)
    config ||= begin
      path = ENV["DOWNLOADER_CONFIG"]
      path ||= File.exist?("config/local.yml") ? "config/local.yml" : "config/default.yml"
      Downloader::Config.load(path)
    end
    config.validate!

    command = argv.shift&.to_s
    args = argv

    case command
    when "auth"
      Commands::Auth.new(args, config).run
    when "download"
      Commands::Download.new(args, config).run
    when "fetch"
      Commands::Fetch.new(args, config).run
    when "list"
      Commands::List.new(args, config).run
    when "export-ids"
      Commands::ExportIds.new(args, config).run
    when "resume"
      Commands::Resume.new(args, config).run
    when "status"
      Commands::Status.new(args, config).run
    when "verify-photos"
      Commands::VerifyPhotos.new(args, config).run
    else
      usage
      exit 1
    end
  end

  def self.usage
    $stderr.puts <<~USAGE
      Usage: downloader <command> [options]

      Commands:
        auth          Authenticate with Google (generate OAuth token)
        list          List photos or Drive files
        export-ids    Export file IDs to a text file (photos or drive)
        fetch         Fetch metadata for a photo or Drive file
        download      Download a photo or Drive file by ID
        resume        Resume failed/pending downloads
        status        Show download status summary
        verify-photos Check downloaded photos for original resolution

      Run "downloader <command> --help" for command-specific help.
    USAGE
  end
end
