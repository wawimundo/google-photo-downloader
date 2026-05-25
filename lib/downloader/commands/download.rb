require "concurrent"
require "json"

module Downloader
  module Commands
    class Download
      Record = Struct.new(:file_id, :total_bytes, keyword_init: true)

      def initialize(args, config)
        @args = args
        @config = config
        @api = API::Client.new(config)
        @state = Downloader::State.new(config.database_path)
        @state.ensure_schema!
        @photo_organizer = FileOrganizer.new(config.photos_root, preserve_filename: config.preserve_filename?)
        @drive_organizer = FileOrganizer.new(config.output_root, preserve_filename: config.preserve_filename?)

        # Refresh token before downloading to avoid expired token issues.
        # The API calls in fetch_download_info also refresh, but doing it
        # up-front ensures the first parallel download gets a fresh token.
        @api.refresh_token!

        # Read the fresh access token from the token file (refresh_token!
        # updates the file but sets @credentials to nil).
        token_file = File.expand_path(@config.token_file)
        fresh_token = JSON.parse(File.read(token_file))["access_token"]

        @downloader = ChunkedDownloader.new(@state, config, oauth_token: fresh_token)
        @photos_cache = {}
      end

      def run
        force = @args.delete("--force")
        if @args.include?("--ids-file")
          download_from_ids_file(force)
        elsif @args.empty?
          puts "Downloading pending and failed items..."
          download_pending(force)
        else
          @args.each { |id| download_by_id(id, force) }
        end
      end

      private

      def download_pending(force)
        scope = force ? :all : nil
        pending = @state.get_pending_or_all(scope: scope)
        if pending.empty?
          puts "Nothing to download."
          return
        end

        puts "Found #{pending.size} item(s) to download."
        download_all(pending, force: force)
      end

      def download_by_id(id, force = false)
        info = fetch_download_info(id)
        unless info
          warn "Could not resolve ID #{id} — Photos IDs need 'export-ids' first; Drive IDs work standalone."
          return
        end

        record = @state.get_by_id(file_id: id, source: info[:source])
        if record && record.status == "done" && !force
          puts "Already downloaded: #{record.local_path}"
          return
        end

        if record && record.status == "done" && force
          puts "Force re-downloading: #{record.local_path}"
        elsif record && File.exist?(record.local_path)
          puts "File missing on disk — re-downloading: #{record.local_path}"
        end

        local_path = if record&.local_path
          record.local_path
        elsif info[:source] == "photos"
          @photo_organizer.organize_for_photo(id, {
            filename: info[:filename],
            mime_type: info[:mime_type],
            date: info[:date],
          })
        else
          @drive_organizer.organize_for_drive(info[:file])
        end

        @state.mark_pending(
          file_id: id,
          source: info[:source],
          remote_name: info[:filename] || info[:file]&.name || id,
          local_path: local_path,
          total_bytes: info[:size],
          mime_type: info[:mime_type],
        )

        download_file(id, local_path, info, force: force)
      end

      def download_all(records, force: false)
        pool = Concurrent::FixedThreadPool.new(@config.download_concurrency)
        mutex = Mutex.new
        counts = { photos: 0, photos_original: 0, drive: 0, failed: 0 }

        futures = records.map do |record|
          Concurrent::Future.execute(pool: pool) do
            retries = 0
            begin
              info = fetch_download_info(record.file_id)
              next unless info
              result = download_file(record.file_id, record.local_path, info, force: force)
              mutex.synchronize do
                if result
                  if info[:source] == "photos"
                    counts[:photos] += 1
                    counts[:photos_original] += 1 if original_resolution_url?(info[:url])
                  else
                    counts[:drive] += 1
                  end
                else
                  counts[:failed] += 1
                end
              end
            rescue API::AuthError => e
              mutex.synchronize { counts[:failed] += 1 }
              @state.mark_failed(
                file_id: record.file_id,
                source: record.source,
                error_message: e.message,
              )
              warn "  Failed #{record.file_id}: #{e.message}"
            rescue API::Error => e
              retries += 1
              if retries <= @config.max_retries
                delay = [@config.retry_base_delay ** retries, 60].min
                warn "  Retry #{retries}/#{@config.max_retries} for #{record.file_id}: #{e.message}. Waiting #{delay}s..."
                sleep delay
                retry
              end
              mutex.synchronize { counts[:failed] += 1 }
              @state.mark_failed(
                file_id: record.file_id,
                source: record.source,
                error_message: e.message,
              )
              warn "  Failed #{record.file_id}: #{e.message}"
            rescue => e
              mutex.synchronize { counts[:failed] += 1 }
              @state.mark_failed(
                file_id: record.file_id,
                source: record.source,
                error_message: e.message,
              )
              warn "  Failed #{record.file_id}: #{e.message}"
            end
          end
        end

        futures.each(&:value)
        pool.shutdown
        pool.wait_for_termination(30)
        print_summary(counts)
      end

      def download_file(id, local_path, info, force: false)
        url = info[:url]
        unless url
          warn "  No download URL for #{id}"
          return false
        end

        record = Record.new(file_id: id, total_bytes: info[:size] || -1)
        success = @downloader.download(
          url,
          local_path,
          record: record,
          source: info[:source],
          resume: !force,
        )

        if success
          puts "  Done: #{local_path}"
        else
          warn "  Failed: #{local_path}"
        end
        success
      end

      def original_resolution_url?(url)
        url&.end_with?("=d", "=dv")
      end

      def print_summary(counts)
        total = counts[:photos] + counts[:drive]
        puts "\n--- Download Summary ---"
        puts "Total downloaded:  #{total}"
        puts "  Photos:          #{counts[:photos]} (#{counts[:photos_original]} at original resolution)"
        puts "  Drive files:     #{counts[:drive]}"
        puts "  Failed:          #{counts[:failed]}" if counts[:failed] > 0
      end

      # Checks @photos_cache first (populated from the picker session sidecar when
      # --ids-file is used), then falls back to live API calls.
      def fetch_download_info(id)
        return @photos_cache[id] if @photos_cache.key?(id)

        info = @api.download_info(id)
        if info && info[:url]
          return { source: "photos", **info }
        end

        drive_info = @api.download_url(id)
        if drive_info && drive_info[:url]
          file = @api.get_drive_file(id)
          return { source: "drive", url: drive_info[:url], filename: drive_info[:filename], mime_type: drive_info[:mime_type], size: drive_info[:size], file: file }
        end

        nil
      rescue API::AuthError => e
        warn "Auth error: #{e.message}. Run 'auth' command first."
        raise
      rescue API::Error
        nil
      end

      def download_from_ids_file(force)
        idx = @args.index("--ids-file")
        ids_file = @args.delete_at(idx + 1)
        @args.delete_at(idx)
        unless ids_file
          warn "Usage: downloader download --ids-file <file.txt>"
          return
        end

        if ids_file.start_with?("--")
          warn "Error: expected file path after --ids-file, got '#{@args.first || ids_file}'. Usage: downloader download --ids-file <file.txt>"
          return
        end

        ids = File.readlines(ids_file, chomp: true).reject(&:empty?)

        if ids.empty?
          puts "No IDs found in #{ids_file}"
          return
        end

        puts "Found #{ids.size} ID(s) in #{ids_file}"

        # Load Photos metadata from the picker session sidecar saved by export-ids.
        # This must happen before the download loop so fetch_download_info can use the cache.
        session_id, keep_session = load_photos_session(ids_file)

        resolved = []
        ids.each do |id|
          begin
            info = fetch_download_info(id)
          rescue API::AuthError => e
            warn "Auth error for #{id}: #{e.message}. Run 'auth' command first."
            @state.mark_failed(file_id: id, source: "drive", error_message: e.message)
            next
          end
          unless info
            session_path = "#{ids_file}.session"
            if session_id
              warn "Could not resolve ID #{id} — picker API returned no data for this ID (item may have been deleted or access revoked)."
            else
              warn "Could not resolve ID #{id} — no .session sidecar found. Run 'export-ids --ids-file #{ids_file}' first to create one."
            end
            @state.mark_failed(file_id: id, source: "drive", error_message: "Could not resolve file info")
            next
          end

          record = @state.get_by_id(file_id: id, source: info[:source])
          if record && record.status == "done" && !force
            puts "Already downloaded: #{record.local_path}"
            next
          end
          if record && record.status == "done" && force
            puts "Force re-downloading: #{record.local_path}"
          end

          local_path = if record&.local_path
            record.local_path
          elsif info[:source] == "photos"
            @photo_organizer.organize_for_photo(id, {
              filename: info[:filename],
              mime_type: info[:mime_type],
              date: info[:date],
            })
          else
            @drive_organizer.organize_for_drive(info[:file])
          end

          @state.mark_pending(
            file_id: id,
            source: info[:source],
            remote_name: info[:filename] || info[:file]&.name || id,
            local_path: local_path,
            total_bytes: info[:size],
            mime_type: info[:mime_type],
          )
          resolved << { file_id: id, local_path: local_path, source: info[:source] }
        end

        return if resolved.empty?

        puts "Downloading #{resolved.size} item(s)..."
        download_all(resolved.map do |r|
          Downloader::State::DownloadRecord.new(
            file_id: r[:file_id],
            source: r[:source],
            remote_name: r[:file_id],
            local_path: r[:local_path],
            bytes_downloaded: 0,
            total_bytes: -1,
            status: "pending",
            mime_type: nil,
          )
        end, force: force)

        cleanup_photos_session(ids_file, session_id) unless keep_session
        puts "Session kept. Run download again or delete #{ids_file}.session when done." if keep_session
      end

      # Reads the .session sidecar written by export-ids photos and pre-fetches all
      # Photos item metadata into @photos_cache so individual get_picker_item calls
      # are not needed (and don't fail after session deletion).
      # Returns [session_id, keep_session] where keep_session is true when
      # export-ids was run with --keep-session (session file prefixed with "keep:").
      def load_photos_session(ids_file)
        session_path = "#{ids_file}.session"
        return [nil, false] unless File.exist?(session_path)

        raw = File.read(session_path).strip
        return [nil, false] if raw.empty?

        keep = raw.start_with?("keep:")
        session_id = keep ? raw[5..] : raw

        puts "Loading Photos metadata from picker session..."
        page_token = nil
        loop do
          result = @api.list_picker_items(session_id, page_size: 100, page_token: page_token)
          break unless result
          items = result["mediaItems"]
          break unless items&.any?
          items.each { |item| @photos_cache[item["id"]] = photo_info_from_item(item) }
          break if result["nextPageToken"].nil? || result["nextPageToken"].empty?
          page_token = result["nextPageToken"]
        end

        puts "Loaded #{@photos_cache.size} Photos item(s) from session."
        [session_id, keep]
      rescue API::Error => e
        warn "Warning: could not load Photos session (#{e.message}). Items may fail to resolve."
        [nil, false]
      end

      def photo_info_from_item(item)
        mf = item["mediaFile"]
        mime = mf&.dig("mimeType").to_s
        suffix = mime.start_with?("video/") ? "=dv" : "=d"
        {
          source: "photos",
          url: mf ? "#{mf["baseUrl"]}#{suffix}" : nil,
          filename: mf&.dig("filename"),
          mime_type: mf&.dig("mimeType"),
          date: item["createTime"]&.to_s[0..9],
          size: -1,
        }
      end

      def cleanup_photos_session(ids_file, session_id)
        return unless session_id

        @api.delete_picker_session(session_id) rescue nil
        File.delete("#{ids_file}.session") rescue nil
        puts "Picker session cleaned up."
      end
    end
  end
end
