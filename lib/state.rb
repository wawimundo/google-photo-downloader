require "sqlite3"
require "json"
require "date"

module Downloader
  class State
    DownloadRecord = Struct.new(
      :file_id, :source, :remote_name, :local_path,
      :bytes_downloaded, :total_bytes, :status,
      :error_message, :mime_type,
      keyword_init: true
    )

    def initialize(db_path)
      @db_path = db_path
      @mutex = Mutex.new
    end

    def ensure_schema!
      connect
      @mutex.synchronize do
        @db.execute("PRAGMA journal_mode=WAL")
        @db.execute(<<~SQL)
          CREATE TABLE IF NOT EXISTS downloads (
            id               INTEGER PRIMARY KEY AUTOINCREMENT,
            file_id          TEXT NOT NULL,
            source           TEXT NOT NULL,
            remote_name      TEXT NOT NULL,
            local_path       TEXT NOT NULL,
            bytes_downloaded INTEGER DEFAULT 0,
            total_bytes      INTEGER DEFAULT -1,
            status           TEXT NOT NULL DEFAULT 'pending',
            error_message    TEXT,
            mime_type        TEXT,
            etag             TEXT,
            created_at       DATETIME DEFAULT (datetime('now')),
            updated_at       DATETIME DEFAULT (datetime('now'))
          )
        SQL
        @db.execute("CREATE INDEX IF NOT EXISTS idx_file_id ON downloads(file_id, source)")
        @db.execute("CREATE INDEX IF NOT EXISTS idx_status ON downloads(status)")
      end
    end

    def mark_pending(file_id:, source:, remote_name:, local_path:, total_bytes: -1, mime_type: nil)
      @mutex.synchronize do
        now = DateTime.now.to_s
        @db.execute(
          "INSERT OR REPLACE INTO downloads (file_id, source, remote_name, local_path, total_bytes, status, bytes_downloaded, created_at, updated_at) VALUES (?, ?, ?, ?, ?, 'pending', 0, ?, ?)",
          [file_id, source, remote_name, local_path, total_bytes, now, now]
        )
        DownloadRecord.new(
          file_id: file_id, source: source, remote_name: remote_name,
          local_path: local_path, bytes_downloaded: 0, total_bytes: total_bytes,
          status: "pending", mime_type: mime_type
        )
      end
    end

    def mark_in_progress(file_id:, source:, bytes_downloaded: 0)
      @mutex.synchronize do
        @db.execute(
          "UPDATE downloads SET status = 'in_progress', bytes_downloaded = ?, updated_at = datetime('now') WHERE file_id = ? AND source = ?",
          [bytes_downloaded, file_id, source]
        )
        record(file_id: file_id, source: source)
      end
    end

    def update_progress(file_id:, source:, bytes_downloaded:)
      @mutex.synchronize do
        @db.execute(
          "UPDATE downloads SET bytes_downloaded = ?, updated_at = datetime('now') WHERE file_id = ? AND source = ? AND status = 'in_progress'",
          [bytes_downloaded, file_id, source]
        )
      end
    end

    def mark_done(file_id:, source:, local_path:)
      @mutex.synchronize do
        @db.execute(
          "UPDATE downloads SET status = 'done', local_path = ?, updated_at = datetime('now') WHERE file_id = ? AND source = ?",
          [local_path, file_id, source]
        )
      end
    end

    def mark_failed(file_id:, source:, error_message: nil)
      @mutex.synchronize do
        @db.execute(
          "UPDATE downloads SET status = 'failed', error_message = ?, updated_at = datetime('now') WHERE file_id = ? AND source = ?",
          [error_message, file_id, source]
        )
      end
    end

    def mark_skipped(file_id:, source:)
      @mutex.synchronize do
        @db.execute(
          "UPDATE downloads SET status = 'skipped', updated_at = datetime('now') WHERE file_id = ? AND source = ?",
          [file_id, source]
        )
      end
    end

    def get_pending(source: nil)
      get_pending_or_all(source: source, scope: :pending)
    end

    def get_pending_or_all(source: nil, scope: nil)
      scope ||= :pending
      @mutex.synchronize do
        if scope == :all
          sql = "SELECT * FROM downloads ORDER BY created_at"
        else
          sql = "SELECT * FROM downloads WHERE status IN ('pending', 'failed') "
          sql += "AND source = ? " if source
          sql += "ORDER BY created_at"
        end
        params = source && scope != :all ? [source] : []
        records(sql, params)
      end
    end

    def record_exists?(file_id:, source:)
      @mutex.synchronize do
        row = @db.get_first_row(
          "SELECT id FROM downloads WHERE file_id = ? AND source = ?",
          [file_id, source]
        )
        !row.nil?
      end
    end

    def get_by_id(file_id:, source:)
      @mutex.synchronize do
        record(file_id: file_id, source: source)
      end
    end

    def summary
      @mutex.synchronize do
        rows = @db.execute(<<~SQL).map { |r| [r["status"], r["COUNT(*)"]] }.to_h
          SELECT status, COUNT(*) FROM downloads GROUP BY status
        SQL
        {
          pending: (rows["pending"] || 0).to_i,
          in_progress: (rows["in_progress"] || 0).to_i,
          done: (rows["done"] || 0).to_i,
          failed: (rows["failed"] || 0).to_i,
          skipped: (rows["skipped"] || 0).to_i,
        }
      end
    end

    def close
      return unless @db
      @db.close
    end

    private

    def connect
      return @db if @db

      @db_path.dirname.mkpath
      @db = SQLite3::Database.new(@db_path.to_s)
      @db.results_as_hash = true
      @db
    rescue Errno::ENOENT
      @db_path.dirname.mkpath
      @db = SQLite3::Database.new(@db_path.to_s)
      @db.results_as_hash = true
      @db
    end

    def record(file_id:, source:)
      row = @db.get_first_row(
        "SELECT * FROM downloads WHERE file_id = ? AND source = ?",
        [file_id, source]
      )
      return nil unless row
      to_record(row)
    end

    def records(sql, params)
      @db.execute(sql, params).map { |row| to_record(row) }
    end

    def to_record(hash)
      DownloadRecord.new(
        file_id: hash["file_id"],
        source: hash["source"],
        remote_name: hash["remote_name"],
        local_path: hash["local_path"],
        bytes_downloaded: hash["bytes_downloaded"].to_i,
        total_bytes: hash["total_bytes"].to_i,
        status: hash["status"],
        error_message: hash["error_message"],
        mime_type: hash["mime_type"],
      )
    end
  end
end
