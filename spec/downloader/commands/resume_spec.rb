RSpec.describe Downloader::Commands::Resume do
  include_context "with tmpdir"

  let(:state)  { build_test_state(tmpdir) }
  let(:config) { build_test_config(tmpdir) }

  before do
    allow(Downloader::State).to receive(:new).and_return(state)
    allow(state).to receive(:ensure_schema!).and_call_original
  end

  after { state.close }

  subject(:command) { described_class.new(args, config) }

  describe "#run with no flags" do
    let(:args) { [] }

    context "when there are no pending or failed items" do
      it "prints a message saying nothing to resume" do
        expect { command.run }.to output(/No pending or failed/).to_stdout
      end
    end

    context "when there are pending items" do
      before do
        state.mark_pending(file_id: "ph1", source: "photos", remote_name: "img.jpg", local_path: "/img.jpg")
        state.mark_pending(file_id: "ph2", source: "photos", remote_name: "vid.mp4", local_path: "/vid.mp4")
        state.mark_failed(file_id: "ph2", source: "photos", error_message: "connection reset")
      end

      it "prints the count of items to resume" do
        expect { command.run }.to output(/2 item/).to_stdout
      end

      it "lists each item's file_id" do
        expect { command.run }.to output(/ph1/).to_stdout
        expect { command.run }.to output(/ph2/).to_stdout
      end

      it "prints the error message for failed items" do
        expect { command.run }.to output(/connection reset/).to_stdout
      end

      it "does not reset the records to pending without --force" do
        command.run
        record = state.get_by_id(file_id: "ph2", source: "photos")
        expect(record.status).to eq("failed")
      end
    end
  end

  describe "#run with --force" do
    let(:args) { ["--force"] }

    before do
      state.mark_pending(file_id: "f1", source: "drive", remote_name: "x.zip", local_path: "/x.zip", total_bytes: 1024)
      state.mark_failed(file_id: "f1", source: "drive", error_message: "timeout")
    end

    it "re-queues items so that they appear in the pending set" do
      # mark_pending inserts a new row (no UNIQUE constraint on file_id+source),
      # so after --force the pending set includes a fresh pending record for f1.
      command.run
      pending_records = state.get_pending
      expect(pending_records.any? { |r| r.file_id == "f1" && r.source == "drive" && r.status == "pending" }).to be(true)
    end

    it "prints a confirmation that items were reset" do
      expect { command.run }.to output(/reset/i).to_stdout
    end
  end

  describe "format_size (private helper)" do
    let(:args) { [] }

    it "formats 0 as '0 B'" do
      expect(command.send(:format_size, 0)).to eq("0 B")
    end

    it "formats 1024 as '1.0 KB'" do
      expect(command.send(:format_size, 1024)).to eq("1.0 KB")
    end

    it "formats 1 MB correctly" do
      expect(command.send(:format_size, 1_048_576)).to eq("1.0 MB")
    end

    it "returns '0 B' for nil" do
      expect(command.send(:format_size, nil)).to eq("0 B")
    end
  end
end
