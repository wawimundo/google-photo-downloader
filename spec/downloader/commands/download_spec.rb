RSpec.describe Downloader::Commands::Download do
  include_context "with tmpdir"

  let(:config)     { build_test_config(tmpdir, max_retries: 1, retry_base_delay: 0, download_concurrency: 1) }
  let(:api)        { instance_double(Downloader::API::Client) }
  let(:downloader) { instance_double(Downloader::ChunkedDownloader) }

  # The Download initializer reads the token file directly, so we rely on
  # build_test_config writing it. We stub API::Client and ChunkedDownloader
  # at the class level to avoid real network activity.
  before do
    allow(Downloader::API::Client).to receive(:new).and_return(api)
    allow(api).to receive(:refresh_token!)
    allow(Downloader::ChunkedDownloader).to receive(:new).and_return(downloader)
    allow(downloader).to receive(:download).and_return(true)
  end

  def build_command(args)
    described_class.new(args, config)
  end

  describe "#run with explicit IDs" do
    let(:drive_info) do
      {
        source:    "drive",
        url:       "https://www.googleapis.com/drive/v3/files/drv1?alt=media",
        filename:  "report.pdf",
        mime_type: "application/pdf",
        size:      2048,
        file:      { "id" => "drv1", "name" => "report.pdf", "mimeType" => "application/pdf" },
      }
    end

    before do
      allow(api).to receive(:download_info).with("drv1").and_return(nil)
      allow(api).to receive(:download_url).with("drv1").and_return({
        url: drive_info[:url], filename: drive_info[:filename],
        mime_type: drive_info[:mime_type], size: drive_info[:size],
      })
      allow(api).to receive(:get_drive_file).with("drv1").and_return(
        { "id" => "drv1", "name" => "report.pdf", "mimeType" => "application/pdf" }
      )
    end

    it "calls download for each provided ID" do
      build_command(["drv1"]).run
      expect(downloader).to have_received(:download)
    end

    it "skips an already-downloaded item without --force" do
      # Pre-mark the record as done.
      state = Downloader::State.new(config.database_path)
      state.ensure_schema!
      state.mark_pending(file_id: "drv1", source: "drive", remote_name: "report.pdf", local_path: "/f.pdf")
      state.mark_done(file_id: "drv1", source: "drive", local_path: "/f.pdf")
      state.close

      expect { build_command(["drv1"]).run }.to output(/Already downloaded/).to_stdout
      expect(downloader).not_to have_received(:download)
    end

    it "re-downloads an already-done item when --force is set" do
      state = Downloader::State.new(config.database_path)
      state.ensure_schema!
      state.mark_pending(file_id: "drv1", source: "drive", remote_name: "report.pdf", local_path: "/f.pdf")
      state.mark_done(file_id: "drv1", source: "drive", local_path: "/f.pdf")
      state.close

      build_command(["--force", "drv1"]).run
      expect(downloader).to have_received(:download).with(anything, anything, hash_including(resume: false))
    end

    it "reuses the existing local_path on --force rather than generating a fallback name" do
      state = Downloader::State.new(config.database_path)
      state.ensure_schema!
      state.mark_pending(file_id: "drv1", source: "drive", remote_name: "report.pdf", local_path: "/original/report.pdf")
      state.mark_done(file_id: "drv1", source: "drive", local_path: "/original/report.pdf")
      state.close

      build_command(["--force", "drv1"]).run
      expect(downloader).to have_received(:download).with(anything, "/original/report.pdf", anything)
    end

    it "downloads with resume enabled when --force is not set" do
      build_command(["drv1"]).run
      expect(downloader).to have_received(:download).with(anything, anything, hash_including(resume: true))
    end

    it "warns when the ID cannot be resolved" do
      allow(api).to receive(:download_info).with("unknown-id").and_return(nil)
      allow(api).to receive(:download_url).with("unknown-id").and_return(nil)
      expect { build_command(["unknown-id"]).run }.to output(/Could not resolve/).to_stderr
    end
  end

  describe "#run with no arguments (download pending/failed)" do
    let(:db_path) { config.database_path }

    context "when the database has pending records" do
      before do
        state = Downloader::State.new(db_path)
        state.ensure_schema!
        state.mark_pending(
          file_id: "pending-drv1", source: "drive",
          remote_name: "file.pdf", local_path: File.join(tmpdir, "file.pdf")
        )
        state.close

        allow(api).to receive(:download_info).with("pending-drv1").and_return(nil)
        allow(api).to receive(:download_url).with("pending-drv1").and_return({
          url: "https://googleapis.com/drive/v3/files/pending-drv1?alt=media",
          filename: "file.pdf", mime_type: "application/pdf", size: 100,
        })
        allow(api).to receive(:get_drive_file).with("pending-drv1").and_return(
          { "id" => "pending-drv1", "name" => "file.pdf", "mimeType" => "application/pdf" }
        )
      end

      it "downloads all pending items" do
        build_command([]).run
        expect(downloader).to have_received(:download).once
      end
    end

    context "when the database is empty" do
      it "prints 'Nothing to download'" do
        expect { build_command([]).run }.to output(/Nothing to download/).to_stdout
        expect(downloader).not_to have_received(:download)
      end
    end

    context "with --force and done records" do
      before do
        state = Downloader::State.new(db_path)
        state.ensure_schema!
        state.mark_pending(
          file_id: "done-1", source: "drive",
          remote_name: "d.zip", local_path: File.join(tmpdir, "d.zip")
        )
        state.mark_done(file_id: "done-1", source: "drive", local_path: File.join(tmpdir, "d.zip"))
        state.close

        allow(api).to receive(:download_info).with("done-1").and_return(nil)
        allow(api).to receive(:download_url).with("done-1").and_return({
          url: "https://googleapis.com/drive/v3/files/done-1?alt=media",
          filename: "d.zip", mime_type: "application/zip", size: 512,
        })
        allow(api).to receive(:get_drive_file).with("done-1").and_return(
          { "id" => "done-1", "name" => "d.zip", "mimeType" => "application/zip" }
        )
      end

      it "re-downloads done items when --force is passed" do
        build_command(["--force"]).run
        expect(downloader).to have_received(:download).with(anything, anything, hash_including(resume: false))
      end
    end
  end

  describe "#run with --ids-file" do
    let(:ids_file)     { File.join(tmpdir, "ids.txt") }
    let(:session_file) { "#{ids_file}.session" }
    let(:session_id)   { "picker-session-xyz" }

    let(:photo_item) do
      {
        "id"         => "ph-1",
        "createTime" => "2024-06-01T00:00:00Z",
        "mediaFile"  => { "baseUrl" => "https://lh3.googleusercontent.com/ph1", "filename" => "beach.jpg", "mimeType" => "image/jpeg" },
      }
    end

    before do
      File.write(ids_file, "ph-1\n")
      File.write(session_file, session_id)
      allow(api).to receive(:list_picker_items).with(session_id, page_size: 100, page_token: nil).and_return({
        "mediaItems"    => [photo_item],
        "nextPageToken" => nil,
      })
      allow(api).to receive(:delete_picker_session).with(session_id)
    end

    it "loads the IDs from the file and downloads them" do
      build_command(["--ids-file", ids_file]).run
      expect(downloader).to have_received(:download).with(anything, anything, hash_including(resume: true))
    end

    it "cleans up the session file when not using --keep-session" do
      build_command(["--ids-file", ids_file]).run
      expect(File.exist?(session_file)).to be(false)
    end

    it "retains the session file when session uses the keep: prefix" do
      File.write(session_file, "keep:#{session_id}")
      build_command(["--ids-file", ids_file]).run
      expect(File.exist?(session_file)).to be(true)
    end

    it "warns when the IDs file does not exist" do
      expect { build_command(["--ids-file", "/nonexistent/ids.txt"]).run }
        .to raise_error(Errno::ENOENT)
    end

    it "prints a message when the IDs file is empty" do
      File.write(ids_file, "\n\n")
      expect { build_command(["--ids-file", ids_file]).run }.to output(/No IDs found/).to_stdout
    end

    context "with --force" do
      before do
        state = Downloader::State.new(config.database_path)
        state.ensure_schema!
        state.mark_pending(
          file_id: "ph-1", source: "photos",
          remote_name: "beach.jpg", local_path: File.join(tmpdir, "photos/beach.jpg")
        )
        state.mark_done(file_id: "ph-1", source: "photos", local_path: File.join(tmpdir, "photos/beach.jpg"))
        state.close
      end

      it "re-downloads items that are already done" do
        build_command(["--ids-file", ids_file, "--force"]).run
        expect(downloader).to have_received(:download).with(anything, anything, hash_including(resume: false))
      end

      it "reuses the existing local_path rather than generating a fallback name" do
        build_command(["--ids-file", ids_file, "--force"]).run
        expect(downloader).to have_received(:download).with(
          anything,
          File.join(tmpdir, "photos/beach.jpg"),
          anything
        )
      end
    end
  end
end
