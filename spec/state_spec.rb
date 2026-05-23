RSpec.describe Downloader::State do
  include_context "with tmpdir"

  let(:state) { build_test_state(tmpdir) }

  after { state.close }

  describe "#ensure_schema!" do
    it "creates the downloads table" do
      state2 = Downloader::State.new(Pathname.new(File.join(tmpdir, "other.db")))
      expect { state2.ensure_schema! }.not_to raise_error
      state2.close
    end

    it "is idempotent (safe to call multiple times)" do
      expect { state.ensure_schema! }.not_to raise_error
    end
  end

  describe "#mark_pending" do
    it "creates a record with pending status" do
      record = state.mark_pending(
        file_id: "photo1", source: "photos",
        remote_name: "photo.jpg", local_path: "/tmp/photo.jpg"
      )
      expect(record.status).to eq("pending")
      expect(record.file_id).to eq("photo1")
      expect(record.source).to eq("photos")
      expect(record.remote_name).to eq("photo.jpg")
      expect(record.local_path).to eq("/tmp/photo.jpg")
      expect(record.bytes_downloaded).to eq(0)
    end

    it "always returns a DownloadRecord with status 'pending' regardless of prior state" do
      state.mark_pending(file_id: "f1", source: "drive", remote_name: "f.txt", local_path: "/tmp/f.txt")
      state.mark_done(file_id: "f1", source: "drive", local_path: "/tmp/f.txt")

      record = state.mark_pending(file_id: "f1", source: "drive", remote_name: "f.txt", local_path: "/tmp/f.txt")
      # mark_pending returns a freshly constructed DownloadRecord with status pending
      # (note: the DB may have multiple rows because there is no UNIQUE constraint on file_id+source)
      expect(record.status).to eq("pending")
      expect(record.bytes_downloaded).to eq(0)
    end

    it "stores total_bytes in the database" do
      state.mark_pending(
        file_id: "f2", source: "drive",
        remote_name: "img.jpg", local_path: "/tmp/img.jpg",
        total_bytes: 1024, mime_type: "image/jpeg"
      )
      record = state.get_by_id(file_id: "f2", source: "drive")
      expect(record.total_bytes).to eq(1024)
    end

    it "accepts a mime_type parameter (returned in the DownloadRecord struct)" do
      record = state.mark_pending(
        file_id: "f3", source: "drive",
        remote_name: "img.jpg", local_path: "/tmp/img.jpg",
        mime_type: "image/jpeg"
      )
      # mime_type is passed through to the returned struct
      expect(record.mime_type).to eq("image/jpeg")
    end
  end

  describe "#mark_in_progress" do
    before do
      state.mark_pending(file_id: "f1", source: "photos", remote_name: "p.jpg", local_path: "/p.jpg")
    end

    it "transitions status to in_progress" do
      state.mark_in_progress(file_id: "f1", source: "photos")
      record = state.get_by_id(file_id: "f1", source: "photos")
      expect(record.status).to eq("in_progress")
    end

    it "records bytes_downloaded" do
      state.mark_in_progress(file_id: "f1", source: "photos", bytes_downloaded: 512)
      record = state.get_by_id(file_id: "f1", source: "photos")
      expect(record.bytes_downloaded).to eq(512)
    end
  end

  describe "#update_progress" do
    before do
      state.mark_pending(file_id: "f1", source: "photos", remote_name: "p.jpg", local_path: "/p.jpg")
      state.mark_in_progress(file_id: "f1", source: "photos")
    end

    it "updates bytes_downloaded while in_progress" do
      state.update_progress(file_id: "f1", source: "photos", bytes_downloaded: 2048)
      record = state.get_by_id(file_id: "f1", source: "photos")
      expect(record.bytes_downloaded).to eq(2048)
    end

    it "does not update records that are not in_progress" do
      state.mark_done(file_id: "f1", source: "photos", local_path: "/p.jpg")
      state.update_progress(file_id: "f1", source: "photos", bytes_downloaded: 9999)
      record = state.get_by_id(file_id: "f1", source: "photos")
      expect(record.bytes_downloaded).not_to eq(9999)
    end
  end

  describe "#mark_done" do
    before do
      state.mark_pending(file_id: "f1", source: "photos", remote_name: "p.jpg", local_path: "/p.jpg")
    end

    it "transitions status to done" do
      state.mark_done(file_id: "f1", source: "photos", local_path: "/done/p.jpg")
      record = state.get_by_id(file_id: "f1", source: "photos")
      expect(record.status).to eq("done")
    end

    it "updates local_path" do
      state.mark_done(file_id: "f1", source: "photos", local_path: "/final/p.jpg")
      record = state.get_by_id(file_id: "f1", source: "photos")
      expect(record.local_path).to eq("/final/p.jpg")
    end
  end

  describe "#mark_failed" do
    before do
      state.mark_pending(file_id: "f1", source: "drive", remote_name: "d.zip", local_path: "/d.zip")
    end

    it "transitions status to failed" do
      state.mark_failed(file_id: "f1", source: "drive", error_message: "timeout")
      record = state.get_by_id(file_id: "f1", source: "drive")
      expect(record.status).to eq("failed")
    end

    it "stores the error message" do
      state.mark_failed(file_id: "f1", source: "drive", error_message: "connection refused")
      record = state.get_by_id(file_id: "f1", source: "drive")
      expect(record.error_message).to eq("connection refused")
    end
  end

  describe "#mark_skipped" do
    it "transitions status to skipped" do
      state.mark_pending(file_id: "f1", source: "drive", remote_name: "x", local_path: "/x")
      state.mark_skipped(file_id: "f1", source: "drive")
      record = state.get_by_id(file_id: "f1", source: "drive")
      expect(record.status).to eq("skipped")
    end
  end

  describe "#get_pending" do
    it "returns records with pending and failed status" do
      state.mark_pending(file_id: "p1", source: "drive", remote_name: "a", local_path: "/a")
      state.mark_pending(file_id: "p2", source: "drive", remote_name: "b", local_path: "/b")
      state.mark_pending(file_id: "p3", source: "drive", remote_name: "c", local_path: "/c")
      state.mark_failed(file_id: "p3", source: "drive", error_message: "err")

      records = state.get_pending
      statuses = records.map(&:status)
      expect(statuses).to include("pending", "failed")
    end

    it "does not return done or skipped records" do
      state.mark_pending(file_id: "d1", source: "drive", remote_name: "d", local_path: "/d")
      state.mark_done(file_id: "d1", source: "drive", local_path: "/d")

      state.mark_pending(file_id: "s1", source: "drive", remote_name: "s", local_path: "/s")
      state.mark_skipped(file_id: "s1", source: "drive")

      records = state.get_pending
      ids = records.map(&:file_id)
      expect(ids).not_to include("d1", "s1")
    end

    it "filters by source when provided" do
      state.mark_pending(file_id: "ph1", source: "photos", remote_name: "x", local_path: "/x")
      state.mark_pending(file_id: "dr1", source: "drive",  remote_name: "y", local_path: "/y")

      records = state.get_pending(source: "photos")
      expect(records.map(&:source)).to all(eq("photos"))
    end
  end

  describe "#get_pending_or_all" do
    it "returns all records (any status) when scope is :all" do
      state.mark_pending(file_id: "f1", source: "drive", remote_name: "a", local_path: "/a")
      state.mark_pending(file_id: "f2", source: "drive", remote_name: "b", local_path: "/b")
      state.mark_done(file_id: "f2", source: "drive", local_path: "/b")

      records = state.get_pending_or_all(scope: :all)
      ids = records.map(&:file_id)
      expect(ids).to include("f1", "f2")
    end
  end

  describe "#record_exists?" do
    it "returns true when the record exists" do
      state.mark_pending(file_id: "existing", source: "drive", remote_name: "x", local_path: "/x")
      expect(state.record_exists?(file_id: "existing", source: "drive")).to be(true)
    end

    it "returns false when the record does not exist" do
      expect(state.record_exists?(file_id: "ghost", source: "drive")).to be(false)
    end

    it "distinguishes by source" do
      state.mark_pending(file_id: "f1", source: "photos", remote_name: "x", local_path: "/x")
      expect(state.record_exists?(file_id: "f1", source: "drive")).to be(false)
    end
  end

  describe "#get_by_id" do
    it "returns the DownloadRecord for a known file_id and source" do
      state.mark_pending(file_id: "img1", source: "photos", remote_name: "img.jpg", local_path: "/img.jpg")
      record = state.get_by_id(file_id: "img1", source: "photos")
      expect(record).to be_a(Downloader::State::DownloadRecord)
      expect(record.file_id).to eq("img1")
    end

    it "returns nil for an unknown ID" do
      expect(state.get_by_id(file_id: "unknown", source: "drive")).to be_nil
    end
  end

  describe "#summary" do
    it "returns zero counts when the database is empty" do
      summary = state.summary
      expect(summary[:pending]).to eq(0)
      expect(summary[:done]).to eq(0)
      expect(summary[:failed]).to eq(0)
      expect(summary[:in_progress]).to eq(0)
      expect(summary[:skipped]).to eq(0)
    end

    it "counts records by status correctly" do
      state.mark_pending(file_id: "a", source: "drive", remote_name: "a", local_path: "/a")
      state.mark_pending(file_id: "b", source: "drive", remote_name: "b", local_path: "/b")
      state.mark_done(file_id: "b", source: "drive", local_path: "/b")
      state.mark_pending(file_id: "c", source: "drive", remote_name: "c", local_path: "/c")
      state.mark_failed(file_id: "c", source: "drive", error_message: "err")

      summary = state.summary
      expect(summary[:pending]).to eq(1)
      expect(summary[:done]).to eq(1)
      expect(summary[:failed]).to eq(1)
    end
  end
end
