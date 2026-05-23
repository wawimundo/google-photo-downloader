module Downloader
  module Commands
    class Status
      def initialize(_args, config)
        @config = config
        @state = Downloader::State.new(config.database_path)
        @state.ensure_schema!
      end

      def run
        summary = @state.summary
        total = summary.values.sum

        puts "Download Status"
        puts "*" * 25
        puts "  Done:     #{summary[:done]}"
        puts "  Pending:  #{summary[:pending]}"
        puts "  Failed:   #{summary[:failed]}"
        puts "  In prog:  #{summary[:in_progress]}"
        puts "  Skipped:  #{summary[:skipped]}"
        puts "-" * 25
        puts "  Total:    #{total}"
      end
    end
  end
end
