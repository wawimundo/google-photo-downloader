require "json"

module Downloader
  module Commands
    class Fetch
      def initialize(args, config)
        @args = args
        @config = config
        @api = API::Client.new(config)
      end

      def run
        if @args.empty?
          warn "Usage: downloader fetch <photo_id> [file_id]"
          exit 1
        end

        @args.each { |id| fetch_item(id) }
      end

      private

      def fetch_item(id)
        info = @api.download_info(id)
        if info && info[:url]
          puts_photo_info(id, info)
          return
        end

        file = @api.get_drive_file(id)
        if file
          puts_drive_info(file)
          return
        end

        warn "Item not found: #{id}"
      end

      def puts_photo_info(id, info)
        puts JSON.pretty_generate({
          id: id,
          source: "photos",
          filename: info[:filename],
          mime_type: info[:mime_type],
          date: info[:date],
          url: info[:url],
        })
      end

      def puts_drive_info(file)
        puts JSON.pretty_generate({
          id: file.id,
          source: "drive",
          name: file.name,
          mime_type: file.mime_type,
          size: file.file_size,
          created: file.created_time,
          modified: file.modified_time,
        })
      end
    end
  end
end
