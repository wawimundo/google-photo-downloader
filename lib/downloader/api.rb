require "cgi"
require "digest"
require "json"
require "googleauth"

module Downloader
  module API
    class Error < StandardError; end
    class AuthError < Error; end

    PHOTOS_SCOPE = "https://www.googleapis.com/auth/photospicker.mediaitems.readonly"
    DRIVE_SCOPE  = "https://www.googleapis.com/auth/drive.readonly"

    PICKER_BASE = "https://photospicker.googleapis.com/v1"
    DRIVE_BASE  = "https://www.googleapis.com/drive/v3"

    class Client
      def initialize(config)
        @config = config
        @mutex = Mutex.new
        @credentials = nil
        @token_path = nil # memoized expanded path
      end

      def token_path
        @token_path ||= File.expand_path(@config.token_file)
      end

      # --- Google Photos Picker API ---

      def create_picker_session
        with_auth(PHOTOS_SCOPE) do |token|
          body = picker_post(token, "/sessions")
          return nil unless body
          JSON.parse(body)
        end
      end

      def get_picker_session(session_id)
        with_auth(PHOTOS_SCOPE) do |token|
          body = picker_get(token, "/sessions/#{CGI.escape(session_id)}")
          return nil unless body
          JSON.parse(body)
        end
      end

      def delete_picker_session(session_id)
        with_auth(PHOTOS_SCOPE) do |token|
          picker_delete(token, "/sessions/#{CGI.escape(session_id)}")
        end
      end

      def list_picker_items(session_id, page_size: 20, page_token: nil)
        with_auth(PHOTOS_SCOPE) do |token|
          params = { sessionId: session_id, pageSize: page_size }
          params[:pageToken] = page_token if page_token
          body = picker_get(token, "/mediaItems?#{URI.encode_www_form(params)}")
          return nil unless body
          JSON.parse(body)
        end
      end

      def get_picker_item(media_item_id)
        with_auth(PHOTOS_SCOPE) do |token|
          body = picker_get(token, "/mediaItems/#{CGI.escape(media_item_id)}")
          return nil unless body
          JSON.parse(body)
        end
      end

      # Returns download metadata for a Photos item by its picker media item ID.
      # Appends =d (photo) or =dv (video) to the baseUrl per the Picker API spec.
      def download_info(id)
        item = get_picker_item(id)
        return nil unless item

        mf = item["mediaFile"]
        mime = mf&.dig("mimeType").to_s
        suffix = mime.start_with?("video/") ? "=dv" : "=d"
        {
          url: mf ? "#{mf["baseUrl"]}#{suffix}" : nil,
          filename: mf&.dig("filename"),
          mime_type: mf&.dig("mimeType"),
          date: item["createTime"]&.to_s[0..9],
        }
      rescue API::Error
        nil
      end

      # --- Google Drive API ---

      def list_drive(page_size: 20, page_token: nil, q: nil)
        with_auth(DRIVE_SCOPE) do |token|
          params = { pageSize: page_size, q: q || "mimeType contains 'image/' OR mimeType contains 'video/'" }
          params[:pageToken] = page_token if page_token
          path = "/files?fields=nextPageToken,files(id,name,mimeType,size,createdTime,modifiedTime,webContentLink,shortcutDetails)&#{URI.encode_www_form(params)}"
          body = drive_get(token, path)
          return nil unless body
          JSON.parse(body)
        end
      end

      def get_drive_file(id)
        with_auth(DRIVE_SCOPE) do |token|
          path = "/files/#{CGI.escape(id)}?fields=id,name,mimeType,size,createdTime,modifiedTime,webContentLink,shortcutDetails"
          body = drive_get(token, path)
          return nil unless body
          JSON.parse(body)
        end
      end

      def download_url(id)
        file = get_drive_file(id)
        return nil unless file
        {
          url: "https://www.googleapis.com/drive/v3/files/#{CGI.escape(id)}?alt=media",
          filename: file["name"],
          mime_type: file["mimeType"],
          size: file["size"]&.to_i || -1,
        }
      end

      def refresh_token!
        @mutex.synchronize do
          # Try scoped files first, fall back to main token file.
          scopes_to_refresh = [PHOTOS_SCOPE, DRIVE_SCOPE].filter_map do |scope|
            path = token_file_path(scope)
            path.exist? ? path : nil
          end
          scopes_to_refresh.unshift(Pathname.new(token_path)) if File.exist?(token_path)

          scopes_to_refresh.each do |path|
            hash = JSON.parse(path.read)
            next unless hash["refresh_token"]

            hash["client_id"] = @config.client_id
            hash["client_secret"] = @config.client_secret
            creds = build_credentials(hash)
            begin
              creds.refresh!
            rescue Google::Auth::AuthorizationError, Signet::AuthorizationError
              raise AuthError, "Token has been revoked or expired. Run 'degoog-auth' to re-authenticate."
            end
            hash["access_token"] = creds.access_token
            hash["expires_at"] = creds.expires_at.to_i if creds.expires_at
            path.write(hash.to_json)
          end
          @credentials = nil
        end
      end

      private

      def with_auth(scope)
        token = load_token(scope)
        setup_credentials(token)
        ensure_valid_token(scope)
        yield(@credentials)
      rescue AuthError
        raise
      rescue API::Error
        raise
      rescue => e
        raise AuthError, e.message
      end

      def ensure_valid_token(scope)
        return unless @credentials.expired?
        if @credentials.refresh_token.nil?
          raise AuthError, "Token expired and no refresh token. Run 'auth' command first."
        end
        begin
          @credentials.refresh!
        rescue Google::Auth::AuthorizationError, Signet::AuthorizationError
          raise AuthError, "Token has been revoked or expired. Run 'degoog-auth' to re-authenticate."
        rescue StandardError => e
          raise Error, "Token refresh network error: #{e.message}"
        end
        path = token_file_path(scope)
        save_path = path.exist? ? path : Pathname.new(token_path)
        if save_path.exist?
          hash = JSON.parse(save_path.read)
          hash["access_token"] = @credentials.access_token
          hash["expires_at"] = @credentials.expires_at.to_i if @credentials.expires_at
          save_path.write(hash.to_json)
        end
      end

      def setup_credentials(token_hash = nil)
        return if @credentials
        @credentials = build_credentials(token_hash)
      end

      def build_credentials(token_hash = nil)
        creds = Google::Auth::UserRefreshCredentials.new(
          client_id: @config.client_id,
          client_secret: @config.client_secret,
          token_credential_uri: "https://oauth2.googleapis.com/token",
        )
        if token_hash
          creds.access_token = token_hash["access_token"]
          creds.refresh_token = token_hash["refresh_token"] if token_hash["refresh_token"]
          if token_hash["expires_at"]
            creds.expires_at = Time.at(token_hash["expires_at"].to_i)
          elsif token_hash["expires_in"]
            creds.expires_at = Time.now + token_hash["expires_in"].to_i
          end
        end
        creds
      end

      def api_get(host, base, token, path)
        Net::HTTP.start(host, 443, use_ssl: true, open_timeout: 30) do |http|
          req = Net::HTTP::Get.new(base + path)
          req["Authorization"] = "Bearer #{token.access_token}"
          resp = http.request(req)
          unless resp.code == "200"
            msg = "HTTP #{resp.code} from #{base}#{path}"
            raise Error, msg
          end
          resp.body
        end
      rescue SocketError, Errno::ECONNREFUSED, Net::OpenTimeout => e
        raise Error, "Network error: #{e.message}"
      end

      def api_post(host, base, token, path, body = "{}")
        Net::HTTP.start(host, 443, use_ssl: true, open_timeout: 30) do |http|
          req = Net::HTTP::Post.new(base + path)
          req["Authorization"] = "Bearer #{token.access_token}"
          req["Content-Type"] = "application/json"
          resp = http.request(req, body)
          unless resp.code == "200"
            msg = "HTTP #{resp.code} from #{base}#{path}"
            raise Error, msg
          end
          resp.body
        end
      rescue SocketError, Errno::ECONNREFUSED, Net::OpenTimeout => e
        raise Error, "Network error: #{e.message}"
      end

      def api_delete(host, base, token, path)
        Net::HTTP.start(host, 443, use_ssl: true, open_timeout: 30) do |http|
          req = Net::HTTP::Delete.new(base + path)
          req["Authorization"] = "Bearer #{token.access_token}"
          resp = http.request(req)
          unless ["200", "204"].include?(resp.code)
            msg = "HTTP #{resp.code} from #{base}#{path}"
            raise Error, msg
          end
          resp.body
        end
      rescue SocketError, Errno::ECONNREFUSED, Net::OpenTimeout => e
        raise Error, "Network error: #{e.message}"
      end

      def drive_get(token, path)
        api_get("www.googleapis.com", DRIVE_BASE, token, path)
      end

      def picker_get(token, path)
        api_get("photospicker.googleapis.com", PICKER_BASE, token, path)
      end

      def picker_post(token, path, body = "{}")
        api_post("photospicker.googleapis.com", PICKER_BASE, token, path, body)
      end

      def picker_delete(token, path)
        api_delete("photospicker.googleapis.com", PICKER_BASE, token, path)
      end

      def load_token(scope)
        path = token_file_path(scope)
        if path.exist?
          JSON.parse(path.read)
        else
          main = Pathname.new(token_path)
          return nil unless main.exist?
          JSON.parse(main.read)
        end
      rescue JSON::ParserError
        nil
      end

      def save_token(hash, scope)
        path = token_file_path(scope)
        path.parent.mkpath
        path.write(hash.to_json)
      end

      def token_file_path(scope)
        Pathname.new(token_path).parent.join(
          "token_#{Digest::MD5.hexdigest(scope)}.json",
        )
      end
    end
  end
end
