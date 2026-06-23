module Downloader
  module Commands
    class List
      PAGE_SIZE = 10
      POLL_INTERVAL = 3
      POLL_TIMEOUT  = 600

      def initialize(args, config)
        @args = args
        @config = config
        @api = API::Client.new(config)
      end

      def run
        source = @args.shift&.to_s&.to_sym || :photos
        raise ArgumentError, "Unknown source: #{source}. Use 'photos' or 'drive'." unless [:photos, :drive].include?(source)

        if source == :photos
          run_photos_picker
        else
          run_drive_list
        end
      end

      private

      # Creates a Picker session, opens the Google Photos Picker in the browser,
      # waits for the user to select items, then lists them.
      def run_photos_picker
        session_id = nil

        session = @api.create_picker_session
        session_id = session["id"]
        picker_uri = session["pickerUri"]

        puts "Google Photos Picker — select photos/videos, then click 'Done'."
        puts "If the browser does not open, visit:"
        puts picker_uri
        puts
        system("open", picker_uri) || system("xdg-open", picker_uri) || system("start", picker_uri)

        puts "Waiting for selection (Ctrl+C to cancel)..."
        wait_for_selection(session_id)

        puts "\nFetching selected items...\n\n"
        page_token = nil
        total = 0
        loop do
          result = @api.list_picker_items(session_id, page_size: PAGE_SIZE, page_token: page_token)
          break unless result
          items = result["mediaItems"]
          break unless items&.any?
          items.each { |item| total += 1; puts_picker_item(item) }
          break if result["nextPageToken"].nil? || result["nextPageToken"].empty?
          page_token = result["nextPageToken"]
        end

        puts "\nTotal: #{total} item(s)" if total > 0
        @api.delete_picker_session(session_id) rescue nil
      rescue API::AuthError => e
        warn "Auth error: #{e.message}. Run 'auth' command to re-authenticate."
      rescue API::Error => e
        warn "API error: #{e.message}"
      rescue Interrupt
        puts "\nCancelled."
        @api.delete_picker_session(session_id) rescue nil if session_id
      end

      def wait_for_selection(session_id)
        deadline = Time.now + POLL_TIMEOUT
        while Time.now < deadline
          sleep POLL_INTERVAL
          status = @api.get_picker_session(session_id)
          return if status&.dig("mediaItemsSet")
          print "."
          $stdout.flush
        end
        warn "\nTimed out waiting for photo selection (#{POLL_TIMEOUT}s)."
      end

      def run_drive_list
        page_token = nil
        total = 0
        loop do
          items = @api.list_drive(page_size: PAGE_SIZE, page_token: page_token)
          break unless items
          break unless items["files"]&.any?
          items["files"].each { |item| total += 1; puts_drive_item(item) }
          break if items["nextPageToken"].nil? || items["nextPageToken"].empty?
          page_token = items["nextPageToken"]
        end
        puts "\nTotal: #{total} item(s)" if total > 0
      rescue API::AuthError
        raise
      rescue API::Error => e
        warn "API error (drive): #{e.message}"
      end

      def puts_picker_item(item)
        date = item["createTime"]&.to_s[0..9] || "N/A"
        name = item.dig("mediaFile", "filename") || "N/A"
        type = item["type"] || "N/A"
        puts "[Photos] #{item["id"].to_s.ljust(40)} #{date} #{name} (#{type})"
      end

      def puts_drive_item(item)
        size = item["size"] ? format_size(item["size"].to_i) : "N/A"
        puts "[Drive]  #{item["id"].ljust(24)} #{item["name"]} (#{size})"
      end

      def format_size(bytes)
        return "0 B" unless bytes
        units = %w[B KB MB GB TB]
        i = 0
        while bytes >= 1024 && i < units.size - 1
          bytes = bytes.to_f / 1024.0
          i += 1
        end
        "#{bytes.round(1)} #{units[i]}"
      end
    end
  end
end
