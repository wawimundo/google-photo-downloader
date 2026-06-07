require "date"
require "pathname"

module Downloader
  module Commands
    class VerifyPhotos
      DIM_THRESHOLD  = 512
      IMG_SIZE_FLOOR = 200_000
      VID_SIZE_FLOOR = 1_000_000

      FolderResult = Struct.new(:date, :total, :ok, :suspect, keyword_init: true)

      def initialize(args, config)
        @args      = args
        @config    = config
        @threshold = parse_threshold_arg || DIM_THRESHOLD
      end

      def run
        if @args.include?("--help")
          print_usage
          return
        end

        root    = Pathname.new(@config.photos_root)
        positional = @args.reject { |a| a.start_with?("--") }
        filter  = parse_filter(positional.first)
        folders = collect_folders(root, filter)

        if folders.empty?
          if root.directory?
            puts "No matching folders found in #{root}"
            puts "Try a different filter, or omit the filter to scan all folders."
          else
            puts "Photos directory not found: #{root}"
            puts "Run 'downloader download' first to download photos."
          end
          puts
          print_usage
          return
        end

        results = scan(folders)
        print_report(results, root, filter)
      end

      private

      def parse_threshold_arg
        idx = @args.index("--threshold")
        return nil unless idx
        val = @args[idx + 1]
        return nil unless val
        val.to_i > 0 ? val.to_i : nil
      end

      def parse_filter(arg)
        return :all unless arg

        case arg
        when /\A(\d{2})(\d{4})-(\d{2})(\d{4})\z/
          s = Date.new($2.to_i, $1.to_i, 1)
          e = Date.new($4.to_i, $3.to_i, -1)
          { range: s..e }
        when /\A(\d{2})(\d{4})\z/
          s = Date.new($2.to_i, $1.to_i, 1)
          e = Date.new($2.to_i, $1.to_i, -1)
          { range: s..e }
        when /\A\d{4}-\d{2}(-\d{2})?\z/
          { prefix: arg }
        else
          { subfolder: arg }
        end
      end

      def collect_folders(root, filter)
        return [] unless root.directory?

        dirs = root.children.select(&:directory?).sort_by(&:basename)

        case filter
        when :all
          dirs
        when Hash
          if filter[:range]
            range = filter[:range]
            dirs.select do |d|
              begin
                d_date = Date.parse(d.basename.to_s)
                range.cover?(d_date)
              rescue ArgumentError
                false
              end
            end
          elsif filter[:prefix]
            prefix = filter[:prefix]
            dirs.select { |d| d.basename.to_s.start_with?(prefix) }
          elsif filter[:subfolder]
            dirs.select { |d| d.basename.to_s == filter[:subfolder] }
          else
            dirs
          end
        else
          dirs
        end
      end

      def scan(folders)
        total = folders.size
        folders.each_with_index.map do |folder, i|
          $stderr.print "\rScanning #{i + 1}/#{total}: #{folder.basename}   "
          $stderr.flush
          files = folder.children.select(&:file?)
          ok_count      = 0
          suspect_count = 0

          files.each do |f|
            if check_file(f) == :ok
              ok_count += 1
            else
              suspect_count += 1
            end
          end

          FolderResult.new(
            date:    folder.basename.to_s,
            total:   files.size,
            ok:      ok_count,
            suspect: suspect_count,
          )
        end.tap { $stderr.print "\r#{' ' * 60}\r" }
      end

      def check_file(path)
        ext = path.extname.downcase
        case ext
        when ".jpg", ".jpeg"
          dims = jpeg_dimensions(path)
          dims ? (dims.min < @threshold ? :suspect : :ok) : size_check(path, IMG_SIZE_FLOOR)
        when ".png"
          dims = png_dimensions(path)
          dims ? (dims.min < @threshold ? :suspect : :ok) : size_check(path, IMG_SIZE_FLOOR)
        when ".heic", ".heif"
          size_check(path, IMG_SIZE_FLOOR)
        when ".mp4", ".mov", ".avi", ".mkv"
          size_check(path, VID_SIZE_FLOOR)
        else
          size_check(path, IMG_SIZE_FLOOR)
        end
      end

      def size_check(path, floor)
        path.size >= floor ? :ok : :suspect
      end

      def jpeg_dimensions(path)
        File.open(path, "rb") do |io|
          return nil unless io.getbyte == 0xFF && io.getbyte == 0xD8
          loop do
            b = io.getbyte
            break if b.nil?
            next unless b == 0xFF
            marker = io.getbyte
            break unless marker
            next if marker == 0xFF
            next if [0x00, 0xD8, 0xD9].include?(marker)
            len_bytes = io.read(2)
            break unless len_bytes&.bytesize == 2
            len = len_bytes.unpack1("n")
            if [0xC0, 0xC1, 0xC2, 0xC3].include?(marker)
              io.read(1)
              dim_bytes = io.read(4)
              return nil unless dim_bytes&.bytesize == 4
              h, w = dim_bytes.unpack("nn")
              return [w, h]
            end
            break if io.pos > 65_536
            io.seek(len - 2, IO::SEEK_CUR) if len > 2
          end
        end
        nil
      rescue
        nil
      end

      PNG_MAGIC = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A].pack("C*").freeze

      def png_dimensions(path)
        File.open(path, "rb") do |io|
          hdr = io.read(24)
          return nil unless hdr&.bytesize == 24
          return nil unless hdr[0..7] == PNG_MAGIC
          w, h = hdr[16..23].unpack("NN")
          [w, h]
        end
      rescue
        nil
      end

      def filter_description(filter)
        case filter
        when :all
          "all folders"
        when Hash
          if filter[:range]
            r = filter[:range]
            "#{r.first.strftime('%b %Y')} – #{r.last.strftime('%b %Y')}"
          elsif filter[:prefix]
            filter[:prefix]
          elsif filter[:subfolder]
            filter[:subfolder]
          end
        end
      end

      def print_usage
        puts <<~USAGE
          Usage: downloader verify-photos [filter] [--threshold N]

          Scans downloaded photos for suspected non-originals (thumbnails or
          low-resolution copies) using JPEG/PNG dimension checks and file size
          heuristics.

          Filter (optional — default scans all folders):
            MMYYYY              Single month, e.g. 062023
            MMYYYY-MMYYYY       Date range,   e.g. 012023-062023
            YYYY-MM-DD          ISO prefix,   e.g. 2023-06
            <subfolder>         Exact folder name under #{@config.photos_root}

          Options:
            --threshold N       Minimum pixel dimension to be considered OK (default: #{DIM_THRESHOLD})
            --help              Show this message
        USAGE
      end

      def print_report(results, root, filter)
        desc        = filter_description(filter)
        total_files = results.sum(&:total)
        total_ok    = results.sum(&:ok)
        total_sus   = results.sum(&:suspect)
        bad_rows    = results.select { |r| r.suspect > 0 }

        puts "Photo Verification Report"
        puts "Scanning: #{root}  |  Filter: #{desc}"
        puts "=" * 57
        puts format("%-12s  %6s  %6s  %7s", "Date", "Files", "OK", "Suspect")
        puts format("%-12s  %6s  %6s  %7s", "-" * 12, "-" * 6, "-" * 6, "-" * 7)

        results.each do |r|
          flag = r.suspect > 0 ? "  <--" : ""
          puts format("%-12s  %6d  %6d  %7d%s", r.date, r.total, r.ok, r.suspect, flag)
        end

        puts "=" * 57

        pct_ok = total_files > 0 ? (total_ok * 100.0 / total_files).round(1) : 0
        pct_sus = total_files > 0 ? (total_sus * 100.0 / total_files).round(1) : 0
        puts "Totals: #{total_files} files | OK: #{total_ok} (#{pct_ok}%) | " \
             "Suspected non-original: #{total_sus} (#{pct_sus}%)"

        if bad_rows.empty?
          puts "\nAll files look like originals."
        else
          puts "\nDates with suspected non-originals:"
          bad_rows.each do |r|
            pct = (r.suspect * 100.0 / r.total).round(1)
            puts "  #{r.date}   #{r.suspect}/#{r.total}  (#{pct}%)"
          end
          puts "\nTo re-download these items, re-run:"
          puts "  ./bin/downloader download --ids-file <ids-file>"
          puts "  (ensure the .session sidecar is present)"
        end
      end
    end
  end
end
