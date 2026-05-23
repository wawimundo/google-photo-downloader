RSpec.describe Downloader::Commands::Status do
  include_context "with tmpdir"

  let(:state)  { build_test_state(tmpdir) }
  let(:config) { build_test_config(tmpdir) }

  before do
    allow(Downloader::State).to receive(:new).and_return(state)
    allow(state).to receive(:ensure_schema!).and_call_original
  end

  after { state.close }

  subject(:command) { described_class.new([], config) }

  describe "#run" do
    context "with an empty database" do
      it "prints all status counts as zero" do
        expect { command.run }.to output(/Done:\s+0/).to_stdout
        expect { command.run }.to output(/Pending:\s+0/).to_stdout
        expect { command.run }.to output(/Failed:\s+0/).to_stdout
      end

      it "shows a total of 0" do
        expect { command.run }.to output(/Total:\s+0/).to_stdout
      end
    end

    context "with records in various states" do
      before do
        state.mark_pending(file_id: "a", source: "drive", remote_name: "a", local_path: "/a")
        state.mark_pending(file_id: "b", source: "drive", remote_name: "b", local_path: "/b")
        state.mark_done(file_id: "b", source: "drive", local_path: "/b")
        state.mark_pending(file_id: "c", source: "drive", remote_name: "c", local_path: "/c")
        state.mark_failed(file_id: "c", source: "drive", error_message: "err")
        state.mark_pending(file_id: "d", source: "drive", remote_name: "d", local_path: "/d")
        state.mark_in_progress(file_id: "d", source: "drive")
      end

      it "shows correct done count" do
        expect { command.run }.to output(/Done:\s+1/).to_stdout
      end

      it "shows correct pending count" do
        expect { command.run }.to output(/Pending:\s+1/).to_stdout
      end

      it "shows correct failed count" do
        expect { command.run }.to output(/Failed:\s+1/).to_stdout
      end

      it "shows correct in_progress count" do
        expect { command.run }.to output(/In prog:\s+1/).to_stdout
      end

      it "shows the correct total" do
        expect { command.run }.to output(/Total:\s+4/).to_stdout
      end
    end
  end
end
