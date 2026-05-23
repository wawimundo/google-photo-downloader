module Downloader
  module Commands
    class Resume
      def initialize(args, config)
        @args = args
        @config = config
        @state = Downloader::State.new(config.database_path)
        @state.ensure_schema!
      end

      def run
        records = @state.get_pending
        if records.empty?
          puts "No pending or failed downloads to resume."
          return
        end

        puts "Found #{records.size} item(s) to resume."
        records.each do |r|
          puts "  #{r.file_id} [#{r.status}] - #{r.remote_name}"
          puts "    Last progress: #{format_size(r.bytes_downloaded)} / #{format_size(r.total_bytes)}"
          puts "    Error: #{r.error_message}" if r.error_message
        end

        if @args.include?("--force")
          records.each do |r|
            @state.mark_pending(
              file_id: r.file_id,
              source: r.source,
              remote_name: r.remote_name,
              local_path: r.local_path,
              total_bytes: r.total_bytes,
              mime_type: r.mime_type,
            )
            puts "  Reset: #{r.file_id}"
          end
          puts "All items reset to pending."
        else
          puts "Run with --force to reset all items to pending."
        end
      end

      private

      def format_size(bytes)
        return "0 B" unless bytes
        units = %w[B KB MB GB TB]
        i = 0
        while bytes >= 1024 && i < units.size - 1
          bytes /= 1024.0
          i += 1
        end
        "#{bytes.round(1)} #{units[i]}"
      end
    end
  end
end
