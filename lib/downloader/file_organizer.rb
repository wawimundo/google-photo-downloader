require "pathname"

module Downloader
  class FileOrganizer
    def initialize(output_root, preserve_filename: true)
      @output_root = Pathname.new(output_root)
      @preserve_filename = preserve_filename
    end

    def organize_for_photo(id, metadata = {})
      date_str = metadata[:date]&.to_s || ""
      date = date_str.length >= 10 ? date_str[0..9] : ""
      dir = date ? @output_root / date : @output_root
      dir.mkpath

      filename = if @preserve_filename && metadata[:filename]
        metadata[:filename]
      else
        "#{sanitize(id)}#{extension(metadata[:mime_type])}"
      end

      target = dir / filename
      target = fallback_name(target)
      target.to_s
    end

    def organize_for_drive(file)
      dir = @output_root
      dir.mkpath

      name = file.is_a?(Hash) ? file["name"] : file.name
      id = file.is_a?(Hash) ? file["id"] : file.id
      mime_type = file.is_a?(Hash) ? file["mimeType"] : file.mime_type

      filename = @preserve_filename ? name : "#{sanitize(id)}#{extension(mime_type)}"
      target = dir / filename
      target = fallback_name(target)
      target.to_s
    end

    private

    def sanitize(name)
      name.to_s.gsub(/[^a-zA-Z0-9._-]/, "_")
    end

    def extension(mime_type)
      case mime_type
      when /jpeg|jpg/
        ".jpg"
      when /png/
        ".png"
      when /gif/
        ".gif"
      when /webp/
        ".webp"
      when /bmp/
        ".bmp"
      when /heic|heif/
        ".heic"
      when /mp4/
        ".mp4"
      when /mov/
        ".mov"
      when /avi/
        ".avi"
      when /mkv/
        ".mkv"
      when /pdf/
        ".pdf"
      when /zip/
        ".zip"
      else
        ".bin"
      end
    end

    def fallback_name(target)
      counter = 1
      while target.exist?
        ext = extension_from_path(target)
        base = "#{target.basename(".#{ext}")}_#{counter}"
        target = target.dirname / "#{base}#{ext}"
        counter += 1
      end
      target
    end

    def extension_from_path(path)
      path.extname.delete_prefix(".")
    end
  end
end
