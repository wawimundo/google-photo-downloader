require "cgi"
require "net/http"
require "pathname"
require "socket"
require "uri"

module Downloader
  module Commands
    class Auth
      PHOTOS_SCOPE = "https://www.googleapis.com/auth/photospicker.mediaitems.readonly"
      DRIVE_SCOPE  = "https://www.googleapis.com/auth/drive.readonly"

      def initialize(_args, config)
        @config = config
      end

      def run
        port = 9000
        redirect_uri = "http://localhost:#{port}"

        server = TCPServer.new("127.0.0.1", port)
        puts "Waiting for authorization on http://localhost:#{port}..."
        puts "A browser window should open automatically."
        puts

        auth_url = build_auth_url(redirect_uri)
        puts "If the browser does not open, visit:"
        puts auth_url
        puts

        # Try to open the URL in the default browser
        system("open", auth_url) || system("xdg-open", auth_url) || system("start", auth_url) || false

        code = wait_for_callback(server)
        server.close

        # Fallback: user pastes the code or the full redirect URL
        if code.nil?
          puts "\nNo browser redirect received. Paste the authorization code or"
          puts "the full redirect URL (http://localhost:9000/?code=...):"
          print "> "
          raw = STDIN.gets&.strip
          if raw.nil? || raw.empty?
            warn "No code provided. Cannot authenticate."
            exit 1
          end
          code = extract_code(raw)
        end

        puts "Exchanging code for token..."

        token = exchange_code(code, redirect_uri)
        if token.nil?
          warn "Failed to exchange authorization code for token."
          warn "Check your client_id and client_secret in config/local.yml."
          warn "Also ensure http://localhost:9000 is added to Authorized redirect URIs in Google Cloud Console."
          exit 1
        end

        save_tokens(token)
        puts "Authentication successful!"
        puts "Token saved to: #{@config.token_file}"
      end

      private

      def build_auth_url(redirect_uri)
        params = {
          client_id: @config.client_id,
          redirect_uri: redirect_uri,
          response_type: "code",
          scope: [PHOTOS_SCOPE, DRIVE_SCOPE].join(" "),
          access_type: "offline",
          prompt: "consent",
        }

        "https://accounts.google.com/o/oauth2/v2/auth?#{URI.encode_www_form(params)}"
      end

      def wait_for_callback(server)
        # Skip browser wait when no display is available
        no_display = ENV["DISPLAY"].nil? && ENV["WAYLAND_DISPLAY"].nil?
        timeout = no_display ? 2 : 120
        readable, = IO.select([server], nil, nil, timeout)
        return nil unless readable

        client = server.accept
        request = client.gets

        # Parse: GET /?code=xxxx&scope=... HTTP/1.1
        match = request&.match(/GET\s.+code=([^&\s]+)/)
        return nil unless match

        client.print("HTTP/1.1 200 OK\r\nContent-Type: text/html\r\n\r\n<html><body><h1>Authorization Successful</h1><p>You can close this window.</p></body></html>")
        client.close

        CGI.unescape(match[1])
      rescue EOFError
        nil
      end

      def extract_code(raw)
        # Try extracting from a full redirect URL
        match = raw.match(/code=([^&\s]+)/)
        return CGI.unescape(match[1]) if match

        # Otherwise treat as the raw code
        raw
      end

      def exchange_code(code, redirect_uri)
        Net::HTTP.start("oauth2.googleapis.com", 443, use_ssl: true) do |http|
          path = "/token"
          body = URI.encode_www_form(
            code: code,
            client_id: @config.client_id,
            client_secret: @config.client_secret,
            redirect_uri: redirect_uri,
            grant_type: "authorization_code",
          )

          req = Net::HTTP::Post.new(path)
          req["Content-Type"] = "application/x-www-form-urlencoded"
          resp = http.request(req, body)

          unless resp.code == "200"
            warn "Token endpoint returned HTTP #{resp.code}"
            warn "Response: #{resp.body[0..500]}"
          end

          JSON.parse(resp.body)
        rescue JSON::ParserError => e
          warn "Failed to parse token response: #{e.message}"
          warn "Response body: #{resp.body[0..500]}"
          nil
        rescue => e
          warn "Token exchange error: #{e.class}: #{e.message}"
          nil
        end
      end

      def save_tokens(token)
        token["client_id"] = @config.client_id
        token["client_secret"] = @config.client_secret
        token["expires_at"] = (Time.now + token["expires_in"].to_i).to_i if token["expires_in"]

        path = Pathname.new(@config.token_file)
        path.parent.mkpath
        path.write(token.to_json)
      end
    end
  end
end
