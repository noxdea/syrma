# frozen_string_literal: true

require_relative "test_helper"
require "syrma/cli"
require "syrma/rake_task"
require "tmpdir"

class EventCodecTest < Minitest::Test
  EVENTS = [
    Zaniah::Input::MouseDown.new(Zaniah::Point.new(1, 2), :left, ["shift"], 1),
    Zaniah::Input::MouseUp.new(Zaniah::Point.new(1, 2), :left, []),
    Zaniah::Input::MouseMove.new(Zaniah::Point.new(3, 4), []),
    Zaniah::Input::ScrollWheel.new(Zaniah::Point.new(1, 2), Zaniah::Point.new(0, 10), nil, []),
    Zaniah::Input::KeyDown.new("ctrl-s", false),
    Zaniah::Input::KeyUp.new("ctrl-s"),
    Zaniah::Input::TextInput.new("text"),
    Zaniah::Input::Composition.new("hel", [0, 3]),
    Zaniah::Input::FileDrop.new(["a.txt"], Zaniah::Point.new(5, 6))
  ].freeze

  def test_all_supported_events_round_trip
    EVENTS.each do |event|
      assert_equal event, Syrma::EventCodec.load(Syrma::EventCodec.dump(event, t: 1.25))
    end
  end

  def test_unknown_events_and_invalid_json_are_rejected
    assert_raises(ArgumentError) { Syrma::EventCodec.dump(Object.new, t: 0) }
    assert_raises(ArgumentError) { Syrma::EventCodec.load('{"type":"Object","fields":{}}') }
    assert_raises(ArgumentError) { Syrma::EventCodec.load("not json") }
  end
end

class RecorderAndCodegenTest < Minitest::Test
  def test_records_target_and_generates_compact_operations
    session = Syrma::Session.new(width: 200, height: 100, text: :none) { |window| CounterApp.mount(window) }
    output = StringIO.new
    recorder = Syrma::Recorder.new(session.driver, output)
    session.test_id("inc").click
    session.type("ab")
    recorder.close
    lines = output.string.lines
    mouse = lines.map { |line| JSON.parse(line) }.find { |record| record["type"] == "MouseDown" }
    assert_equal "inc", mouse.dig("target", "test_id")
    generated = Syrma::Codegen.generate(lines)
    assert_includes generated, 'ui.find(test_id: "inc").click'
    assert_includes generated, 'ui.type("ab")'
    refute_includes generated, 'ui.press("a")'
  ensure
    recorder&.close
    session&.close
  end
end

class CodegenReplayTest < Minitest::Test
  Z = Zaniah

  def mount(window, log)
    window.on_input do |event|
      case event
      when Z::Input::Composition then log << [:compose, event.text]
      when Z::Input::TextInput then log << [:text, event.text]
      end
    end
    window.draw do
      Z::Div.new.flex_col
        .child(Z::Div.new.w(60).h(20).test_id("open").on_mouse_down { |event, _| log << [:open, event.button, event.modifiers, event.click_count] })
        .child(Z::Div.new.w(20).h(20).test_id("knob").on_drag { |event, _| log << [:drag, event.position.x, event.position.y] })
        .child(Z::Div.new.w(60).h(20).on_click { log << :first }.child(Z::Text.new("Delete")))
        .child(Z::Div.new.w(60).h(20).on_click { log << :second }.child(Z::Text.new("Delete")))
        .child(Z::Div.new.w(60).h(20).on_drag { |event, _| log << [:label, event.position.x] }.child(Z::Text.new("Handle")))
    end
  end

  def session(log) = Syrma::Session.new(width: 200, height: 160, text: :none) { |window| mount(window, log) }

  def test_generated_operations_replay_the_recorded_session
    recorded = []
    source = session(recorded)
    output = StringIO.new
    recorder = Syrma::Recorder.new(source.driver, output)
    source.test_id("open").click
    source.test_id("open").double_click
    source.test_id("open").click(button: :middle, modifiers: ["ctrl"])
    source.test_id("open").right_click(modifiers: ["shift"])
    source.test_id("knob").drag_to([100, 60])
    source.button("Delete").nth(1).click
    source.drag([10, 90], [60, 90])
    source.compose("にほ")
    source.commit("日本")
    source.type("Ab \#{1} #2")
    recorder.close

    replayed = []
    target = session(replayed)
    body = Syrma::Codegen.generate(output.string.lines)[/def test_recorded_flow\n(.*?)\n  end/m, 1]
    target.instance_exec { ui = self; binding.local_variable_set(:ui, ui); eval(body, binding) } # rubocop:disable Security/Eval

    assert_equal recorded, replayed
    assert_includes recorded, :second
    assert_equal 1, body.scan("double_click").length
  ensure
    source&.close
    target&.close
  end

  def test_generated_tests_open_a_session_and_reject_broken_recordings
    assert_includes Syrma::Codegen.generate([]), "zaniah_session"
    assert_includes Syrma::Codegen.generate([], framework: :rspec), "zaniah_session"
    error = assert_raises(ArgumentError) { Syrma::Codegen.generate(['{"type":"MouseDown","fields":{}}']) }
    assert_match(/position/, error.message)
    assert_raises(ArgumentError) { Syrma::EventCodec.load('{"type":"MouseDown","fields":{}}') }
  end
end

class ScriptLauncherTest < Minitest::Test
  def test_launches_an_unmodified_run_script_and_finishes_cleanup
    $syrma_legacy_after_run = false
    path = File.expand_path("fixtures/scripts/legacy_app.rb", __dir__)
    session = Syrma::Session.launch_script(path, text: :none)
    session.test_id("legacy").click
    assert_includes session.texts, "Count: 1"
    refute $syrma_legacy_after_run
    session.close
    assert $syrma_legacy_after_run
    assert_equal 0, session.exit_status
  ensure
    session&.close
  end
end

class ScriptOutcomeTest < Minitest::Test
  def launch(source, **options)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "script.rb")
      File.write(path, source, encoding: "UTF-8")
      Syrma::Session.launch_script(path, text: :none, **options)
    end
  end

  WINDOW = 'window = Zaniah::Platform.open_window(width: 90, height: 40); window.draw { Zaniah::Text.new(ARGV.join("+")) }; window.run'

  def test_arguments_and_the_exit_status_are_those_of_the_script
    before = ARGV.dup
    session = launch("#{WINDOW}\nexit ARGV.length", argv: %w[a b])
    assert_equal ["a+b"], session.texts
    assert_nil session.exit_status
    session.close
    assert_equal 2, session.exit_status
    assert_equal before, ARGV
    session.close
  ensure
    session&.close
  end

  def test_applications_run_until_the_session_ends
    session = launch('app = Zaniah::App.new; app.open_window(width: 90, height: 40) { Zaniah::Text.new("app") }; app.run; $syrma_app_ended = true')
    assert_equal ["app"], session.texts
    refute $syrma_app_ended
    session.close
    assert $syrma_app_ended
  ensure
    session&.close
    $syrma_app_ended = nil
  end

  def test_a_script_without_a_window_is_an_error
    assert_match(/did not open a window: .*script\.rb/, assert_raises(Syrma::Error) { launch("nil") }.message)
    assert_raises(Syrma::Error) { launch("exit 3") }
  end
end

class CliTest < Minitest::Test
  def test_doctor_and_help
    out = StringIO.new
    assert_equal 0, Syrma::CLI.run(["doctor"], out: out, err: StringIO.new)
    assert_includes out.string, "zaniah"
    assert_equal 0, Syrma::CLI.run(["help"], out: out, err: StringIO.new)
  end

  def test_prune_and_report
    Dir.mktmpdir("syrma-cli") do |dir|
      with_paths(dir) do
        store = Syrma::Snapshots::Store.new
        store.reset_usage!(full: true)
        used = store.path(test_file: "a_test.rb", test_class: "A", name: "used", ext: "tree.txt")
        unused = File.join(store.root, "a_test", "A", "unused.tree.txt")
        store.write(used, "used")
        store.write(unused, "unused")
        out = StringIO.new
        assert_equal 0, Syrma::CLI.run(%w[snapshots prune --dry-run], out: out, err: StringIO.new)
        assert File.exist?(unused)
        assert_includes out.string, "unused.tree.txt"
        assert_equal 0, Syrma::CLI.run(%w[snapshots prune], out: StringIO.new, err: StringIO.new)
        refute File.exist?(unused)

        artifact = File.join(dir, "artifacts", "Example", "failure")
        FileUtils.mkdir_p(artifact)
        File.write(File.join(artifact, "summary.md"), "failure <unsafe>", encoding: "UTF-8")
        path = Syrma::Report.generate
        html = File.read(path, encoding: "UTF-8")
        assert_includes html, "failure &lt;unsafe&gt;"

        second = File.join(dir, "artifacts", "Example", "other")
        FileUtils.mkdir_p(second)
        File.write(File.join(second, "summary.md"), "second", encoding: "UTF-8")
        assert_includes File.read(Syrma::Report.generate, encoding: "UTF-8"), "second"
      end
    end
  end

  def test_empty_report
    Dir.mktmpdir("syrma-empty-report") do |dir|
      path = Syrma::Report.generate(root: dir)
      assert_includes File.read(path, encoding: "UTF-8"), "No failures recorded"
    end
  end

  def test_rake_tasks_are_defined
    Syrma::RakeTask.new
    %w[syrma:doctor syrma:snapshots:update syrma:snapshots:prune syrma:report].each do |name|
      assert Rake::Task.task_defined?(name), name
    end
  end

  private

  def with_paths(dir)
    keys = %w[SYRMA_SNAPSHOT_DIR SYRMA_ARTIFACTS]
    old = ENV.to_h.slice(*keys)
    ENV["SYRMA_SNAPSHOT_DIR"] = File.join(dir, "snapshots")
    ENV["SYRMA_ARTIFACTS"] = File.join(dir, "artifacts")
    yield
  ensure
    keys.each { |key| old.key?(key) ? ENV[key] = old[key] : ENV.delete(key) }
  end
end
