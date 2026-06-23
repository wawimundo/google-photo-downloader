module Downloader
  module Commands
    class ExportIds
      PAGE_SIZE     = 100
      POLL_INTERVAL = 3
      POLL_TIMEOUT  = 600

      def initialize(args, config)
        @args = args
        @config = config
        @api = API::Client.new(config)
      end

      def run
        keep_session = @args.delete("--keep-session")

        # Extract --output and its value as a pair
        idx = @args.index("--output")
        if idx
          output_arg = @args.delete_at(idx + 1)
          @args.delete_at(idx)
        end

        # Warn on unknown leading flags (e.g. --ids-file which belongs to download)
        while @args.first&.start_with?("--")
          warn "Warning: unknown flag '#{@args.first}' for export-ids (did you mean --output?)"
          @args.shift
        end

        source = parse_source

        # Warn on unknown flags that appear after the source argument
        while @args.first&.start_with?("--")
          warn "Warning: unknown flag '#{@args.first}' for export-ids (did you mean --output?)"
          @args.shift
        end

        output_path = parse_output_path(source, output_arg)

        if source == :photos
          run_photos(output_path, keep_session: keep_session)
        else
          run_drive(output_path)
        end
      end

      private

      def parse_source
        first = @args.first
        if first && !first.start_with?("--")
          @args.shift
          case first
          when "photos" then :photos
          when "drive"  then :drive
          else raise ArgumentError, "Unknown source '#{first}'. Use 'photos' or 'drive'."
          end
        else
          :drive
        end
      end

      def parse_output_path(source, explicit)
        return explicit if explicit
        source == :photos ? "photos_ids.txt" : "drive_ids.txt"
      end

      # --- Google Photos Picker ---

      def run_photos(output_path, keep_session: false)
        session_id, ids = collect_photo_ids
        return if ids.empty?

        Pathname.new(output_path).write(ids.join("\n") + "\n")
        # Keep the session alive — items are only accessible while the session exists.
        # Prefix "keep:" so download --ids-file skips automatic session cleanup.
        session_content = keep_session ? "keep:#{session_id}" : session_id
        Pathname.new("#{output_path}.session").write(session_content)

        puts "Exported #{ids.size} Photos ID(s) to #{output_path}"
        puts "Session saved to #{output_path}.session"
        puts "Run: degoog-download --ids-file #{output_path}"
        if keep_session
          puts "Note: --keep-session was used — the session is NOT deleted after download."
          puts "Clean up manually: rm #{output_path}.session"
        else
          puts "The session will be cleaned up automatically after download completes."
        end
      end

      def collect_photo_ids
        session_id = nil
        ids = []

        session = @api.create_picker_session
        session_id = session["id"]
        picker_uri = session["pickerUri"]

        puts "Google Photos Picker — select photos/videos to export, then click 'Done'."
        puts "If the browser does not open, visit:"
        puts picker_uri
        puts
        system("open", picker_uri) || system("xdg-open", picker_uri) || system("start", picker_uri)

        puts "Waiting for selection (Ctrl+C to cancel)..."
        wait_for_picker(session_id)

        puts "\nCollecting selected IDs..."
        page_token = nil
        loop do
          result = @api.list_picker_items(session_id, page_size: PAGE_SIZE, page_token: page_token)
          break unless result
          items = result["mediaItems"]
          break unless items&.any?
          ids.concat(items.map { |item| item["id"] })
          break if result["nextPageToken"].nil? || result["nextPageToken"].empty?
          page_token = result["nextPageToken"]
        end

        # Do NOT delete the session here — download --ids-file needs it to fetch item metadata.
        [session_id, ids]
      rescue API::AuthError => e
        warn "Auth error: #{e.message}. Run 'auth' command to re-authenticate."
        @api.delete_picker_session(session_id) rescue nil if session_id
        [nil, []]
      rescue API::Error => e
        warn "API error: #{e.message}"
        @api.delete_picker_session(session_id) rescue nil if session_id
        [nil, []]
      rescue Interrupt
        puts "\nCancelled."
        @api.delete_picker_session(session_id) rescue nil if session_id
        [nil, []]
      end

      def wait_for_picker(session_id)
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

      # --- Google Drive ---

      def run_drive(output_path)
        ids = collect_drive_ids
        return if ids.empty?

        Pathname.new(output_path).write(ids.join("\n") + "\n")
        puts "Exported #{ids.size} Drive ID(s) to #{output_path}"
      end

      def collect_drive_ids
        ids = []
        page_token = nil

        loop do
          result = list_drive(page_token)
          break unless result
          files = result["files"]
          break unless files
          ids.concat(files.map { |f| f["id"] })
          break unless result["nextPageToken"]
          page_token = result["nextPageToken"]
        end

        ids
      end

      def list_drive(page_token)
        @api.list_drive(page_size: PAGE_SIZE, page_token: page_token)
      rescue API::AuthError
        raise
      rescue API::Error => e
        warn "API error (drive): #{e.message}"
        nil
      end
    end
  end
end
