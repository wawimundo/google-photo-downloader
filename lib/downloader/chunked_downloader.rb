require "net/http"
require "uri"
require "pathname"
require "time"

module Downloader
  class ChunkedDownloader
    DownloadError = Class.new(StandardError)

    def initialize(state, config, oauth_token: nil)
      @state = state
      @config = config
      @oauth_token = oauth_token.is_a?(String) ? oauth_token : oauth_token&.access_token
      @bytes_total = 0
      @bytes_downloaded = 0
    end

    def download(url, local_path, record:, source:, resume: true)
      uri = URI.parse(url)
      target = Pathname.new(local_path)
      target.dirname.mkpath

      resume_start = 0
      if resume && target.exist?
        resume_start = target.size
      end

      @state.mark_in_progress(
        file_id: record.file_id,
        source: source,
        bytes_downloaded: resume_start,
      )

      @bytes_total = record.total_bytes
      remaining = [@bytes_total - resume_start, 1].max

      bytes_written = 0
      retries = 0
      begin
        bytes_written = download_file(uri, target, resume_start, remaining)

        actual_size = target.size
        @state.mark_done(file_id: record.file_id, source: source, local_path: local_path)
        @bytes_downloaded += actual_size
        puts
        true
      rescue DownloadError => e
        @state.mark_failed(
          file_id: record.file_id,
          source: source,
          error_message: e.message,
        )
        retries += 1
        if retries <= @config.max_retries
          delay = [@config.retry_base_delay ** retries, 60].min
          warn "  Retry #{retries}/#{@config.max_retries}: #{e.message}. Waiting #{delay}s..."
          sleep delay
          retry
        end
        false
      end
    end

    private

    def download_file(uri, target, start_byte, remaining)
      Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https", open_timeout: 30) do |http|
        req = Net::HTTP::Get.new(uri.request_uri)
        req["Range"] = "bytes=#{start_byte}-" if start_byte > 0
        req["Authorization"] = "Bearer #{@oauth_token}" if @oauth_token

        File.open(target, start_byte > 0 ? "ab" : "wb") do |file|
          http.request(req) do |response|
            if response.is_a?(Net::HTTPRedirection)
              redirect_uri = URI.parse(response["Location"])
              return download_file(redirect_uri, target, 0, remaining)
            end

            response.read_body do |chunk|
              file.write(chunk)
              format_progress(target, remaining)
            end
          end
        end
      end
    rescue Net::OpenTimeout, Net::ReadTimeout, SocketError, Errno::ECONNREFUSED, Errno::ETIMEDOUT => e
      raise DownloadError, e.message
    end

    def format_progress(target, remaining)
      bytes = target.size
      bar_width = 30
      if remaining > 1
        percent = (bytes.to_f / remaining * 100).round
        filled = (bar_width * bytes / remaining).to_i
        filled = [filled, bar_width].min
        bar = "#" * filled + " " * (bar_width - filled)
        print "\r  #{File.basename(target)} [#{bar}] #{percent}% (#{format_size(bytes)})"
      else
        print "\r  #{File.basename(target)} #{format_size(bytes)}"
      end
    end

    def format_size(bytes)
      return "#{bytes} B" unless bytes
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
