# frozen_string_literal: true

require_relative "test_helper"
require "syrma/cli"
require "syrma/rake_task"
require "tmpdir"

module ToolPaths
  KEYS = %w[SYRMA_SNAPSHOT_DIR SYRMA_ARTIFACTS SYRMA_UPDATE_SNAPSHOTS CI].freeze

  def setup
    @dir = File.realpath(Dir.mktmpdir("syrma-tools"))
    @old = ENV.to_h.slice(*KEYS)
    KEYS.each { |key| ENV.delete(key) }
    ENV["SYRMA_SNAPSHOT_DIR"] = File.join(@dir, "snapshots")
    ENV["SYRMA_ARTIFACTS"] = File.join(@dir, "artifacts")
  end

  def teardown
    KEYS.each { |key| @old.key?(key) ? ENV[key] = @old[key] : ENV.delete(key) }
    FileUtils.remove_entry(@dir)
  end

  def file(name, text)
    File.join(@dir, name).tap do |path|
      FileUtils.mkdir_p(File.dirname(path))
      File.binwrite(path, text)
    end
  end
end

class CommandLineTest < Minitest::Test
  include ToolPaths

  # Collects the commands that would be started instead of running them.
  def run_cli(*arguments, success: true)
    out, err = StringIO.new, StringIO.new
    cli = Syrma::CLI.new(out: out, err: err)
    @commands = commands = []
    cli.define_singleton_method(:system) { |*command| commands << command; success }
    [cli.run(arguments), out.string, err.string]
  end

  def test_help_and_unknown_commands
    status, help, error = run_cli("help")
    assert_equal [0, ""], [status, error]
    %w[doctor snapshots report record codegen].each { |name| assert_match(/^  #{name}/, help) }
    [[], ["--help"], ["-h"]].each { |arguments| assert_equal [0, help, ""], run_cli(*arguments) }
    assert_equal [1, "", "Unknown command: other\n#{help}"], run_cli("other")
    arguments = ["help"].freeze
    assert_equal 0, Syrma::CLI.run(arguments, out: StringIO.new, err: StringIO.new)
  end

  def test_doctor_describes_the_environment
    status, output, = run_cli("doctor")
    assert_equal 0, status
    assert_includes output, "Ruby           #{RUBY_VERSION} (#{RUBY_PLATFORM})\n"
    assert_includes output, "zaniah         #{Zaniah::VERSION}\n"
    assert_match(/^Bundled font   .*\.ttf$/i, output)
    assert_match(/^YJIT           (enabled|disabled)$/, output)
    assert_match(/^External encoding #{Encoding.default_external.name}$/, output)
  end

  def test_wrong_arguments_are_explained
    {["snapshots"] => /Usage: syrma snapshots/, %w[snapshots other] => /Usage: syrma snapshots/, %w[snapshots prune x y] => /Unknown arguments: x y/,
      %w[report x] => /Unknown arguments: x/, ["record"] => /Usage: syrma record/, %w[record a b c] => /Unknown arguments: b c/, %w[record --other] => /--other/,
      ["codegen"] => /Usage: syrma codegen/, %w[codegen a b] => /Unknown arguments: b/, %w[codegen a --framework other] => /minitest or rspec/}.each do |arguments, message|
      status, output, error = run_cli(*arguments)
      assert_equal [1, ""], [status, output], arguments.inspect
      assert_match message, error
    end
  end

  def test_update_runs_the_tests_again
    assert_equal 0, run_cli("snapshots", "update").first
    assert_equal [[{"SYRMA_UPDATE_SNAPSHOTS" => "1"}, "bundle", "exec", "rake", "test"]], @commands
    assert_empty Syrma::Snapshots::Store.new.unused
    assert_equal 1, run_cli("snapshots", "update", "a_test.rb", "b_test.rb", success: false).first
    assert_equal [[{"SYRMA_UPDATE_SNAPSHOTS" => "1"}, "bundle", "exec", "rake", "test", "TEST=a_test.rb b_test.rb"]], @commands
    # Only some of the tests ran, so the rest cannot be called unused.
    status, _, error = run_cli("snapshots", "prune")
    assert_equal 1, status
    assert_match(/partial/, error)
  end

  def test_prune_removes_only_what_no_test_used
    store = Syrma::Snapshots::Store.new
    assert_equal [0, "", ""], run_cli("snapshots", "prune")
    file("snapshots/x.png", "")
    assert_equal [0, "", ""], run_cli("snapshots", "prune")
    store.reset_usage!(full: true)
    used = store.path(test_file: "a_test.rb", test_class: "A::B", name: "used", ext: "png")
    assert_equal File.join(@dir, "snapshots", "a_test", "A__B", "used.png"), used
    [used, used.sub(".png", ".meta.json"), used.sub("used", "other")].each { |path| store.write(path, "x") }
    names = [File.join(@dir, "snapshots/x.png"), used.sub("used", "other")]
    status, output, = run_cli("snapshots", "prune", "--dry-run")
    assert_equal [0, names.map { |name| "would remove #{name}" }.sort], [status, output.lines(chomp: true).sort]
    assert names.all? { |name| File.exist?(name) }
    _, output, = run_cli("snapshots", "prune")
    assert_equal names.map { |name| "removed #{name}" }.sort, output.lines(chomp: true).sort
    assert_equal ["used.meta.json", "used.png"], Dir[File.join(@dir, "snapshots/**/*.*")].map { |path| File.basename(path) }.sort
  end

  def test_report_is_written_and_opened_on_request
    path = File.join(@dir, "artifacts", "report.html")
    assert_equal [0, "#{path}\n", ""], run_cli("report")
    assert_empty @commands
    assert File.file?(path)
    assert_equal 0, run_cli("report", "--open").first
    assert_equal [path], @commands.map(&:last)
  end

  def test_record_writes_the_input_of_a_script
    script = file("app.rb", <<~RUBY)
      window = Zaniah::Platform.open_window(width: 100, height: 60, title: "Recorded")
      window.draw { Zaniah::Div.new.w(50).h(20).test_id("go").on_click {} }
      window.input(Zaniah::Input::KeyDown.new("x", false))
      window.tick
      point = Zaniah::Point.new(5, 5)
      window.input(Zaniah::Input::MouseDown.new(point, :left, [], 1))
      $syrma_recorded_window = window
    RUBY
    output = File.join(@dir, "out.jsonl")
    assert_equal [0, "#{output}\n", ""], run_cli("record", script, "--out", output)
    records = File.readlines(output, encoding: "UTF-8").map { |line| JSON.parse(line) }
    assert_equal %w[KeyDown MouseDown], records.map { |record| record["type"] }
    assert_equal({"test_id" => "go"}, records.last["target"].slice("test_id"))
    assert records.all? { |record| record["t"].between?(0, 60) }
    # The window is not recorded any longer.
    $syrma_recorded_window.input(Zaniah::Input::KeyDown.new("y", false))
    refute $syrma_recorded_window.closed?
    Dir.chdir(@dir) { assert_equal [0, "recording.jsonl\n", ""], run_cli("record", "app.rb") }
    assert_equal 2, File.readlines(File.join(@dir, "recording.jsonl")).length
  ensure
    $syrma_recorded_window&.close
  end

  def test_codegen_prints_a_test
    recording = file("input.jsonl", "#{Syrma::EventCodec.dump(Zaniah::Input::TextInput.new("日本"), t: 0)}\n\n")
    status, minitest, = run_cli("codegen", recording)
    assert_equal 0, status
    assert_includes minitest, "class RecordedUiTest < Minitest::Test"
    assert_includes minitest, "    ui.type(\"日本\")\n"
    assert_equal [0, minitest, ""], run_cli("codegen", "--framework", "minitest", recording)
    _, rspec, = run_cli("codegen", recording, "--framework", "rspec")
    assert_includes rspec, "RSpec.describe"
    assert_includes rspec, "    ui.type(\"日本\")\n"
    status, _, error = run_cli("codegen", file("bad.jsonl", "{"))
    assert_equal 1, status
    assert_match(/Invalid JSON/, error)
  end

  def test_rake_tasks_stop_when_the_command_fails
    Syrma::RakeTask.new
    {"syrma:doctor" => ["doctor"], "syrma:snapshots:update" => %w[snapshots update], "syrma:snapshots:prune" => %w[snapshots prune], "syrma:report" => ["report"]}.each do |name, command|
      seen = []
      original = Syrma::CLI.method(:run)
      [0, 1].each do |status|
        silence { Syrma::CLI.define_singleton_method(:run) { |arguments| seen << arguments; status } }
        task = Rake::Task[name]
        status.zero? ? task.execute : assert_raises(SystemExit) { task.execute }
      end
      assert_equal command, seen.uniq.first
    ensure
      silence { Syrma::CLI.define_singleton_method(:run, original) }
    end
  end

  def silence
    verbose, $VERBOSE = $VERBOSE, nil
    yield
  ensure
    $VERBOSE = verbose
  end
end

class ReportTest < Minitest::Test
  include ToolPaths

  def test_shows_the_images_and_logs_of_each_failure
    file("artifacts/A/one/summary.md", "first <&>")
    %w[expected.png actual.png diff.png screenshot.png].each { |name| file("artifacts/A/one/#{name}", "") }
    file("artifacts/A/one/tree.txt", "div <x>\n")
    file("artifacts/A/one/events.log", "é")
    file("artifacts/B/t & o/summary.md", "second")
    file("artifacts/B/t & o/screenshot.png", "")
    file("artifacts/B/none/tree.txt", "without a summary")
    html = File.read(Syrma::Report.generate, encoding: "UTF-8")
    assert_equal ["one", "t &amp; o"], html.scan(%r{<h2>(.*?)</h2>}).flatten
    assert_equal ["A/one/expected.png", "A/one/actual.png", "A/one/diff.png", "A/one/screenshot.png", "B/t &amp; o/screenshot.png"], html.scan(/src="(.*?)"/).flatten
    assert_includes html, "<pre>first &lt;&amp;&gt;</pre>"
    assert_includes html, "<summary>tree.txt</summary><pre>div &lt;x&gt;\n</pre>"
    assert_includes html, "<summary>events.log</summary><pre>é</pre>"
    refute_includes html, "without a summary"
    refute_includes html, "No failures"
    other = File.join(@dir, "deep", "other.html")
    assert_equal other, Syrma::Report.generate(root: File.join(@dir, "empty"), output: other)
    assert_includes File.read(other, encoding: "UTF-8"), "No failures"
  end
end

class SnapshotStoreTest < Minitest::Test
  include ToolPaths

  def test_environment_decides_where_and_how
    store = ->(env) { Syrma::Snapshots::Store.new(env: env) }
    assert_equal File.expand_path("a"), store.({"SYRMA_SNAPSHOT_DIR" => "a"}).root
    assert_equal File.expand_path(Syrma.configuration.snapshot_dir), store.({}).root
    assert_equal File.expand_path("b"), Syrma::Snapshots::Store.new(root: "b").root
    assert_equal [true, false, false], ["1", "0", nil].map { |value| store.({"SYRMA_UPDATE_SNAPSHOTS" => value}).update? }
    assert_equal [true, false, false], ["true", "", nil].map { |value| store.({"CI" => value}).ci? }
    ["a b", "", "a/b", "a.b", "é", "a\nb"].each do |name|
      assert_raises(ArgumentError, name.inspect) { store.({}).path(test_file: "t.rb", test_class: "T", name: name, ext: "png") }
    end
  end

  def test_screenshot_limits
    session = Syrma::Session.new(width: 10, height: 10, text: :none) { |window| window.draw { Zaniah::Div.new.w_full.h_full.bg("#808080") } }
    store = Syrma::Snapshots::Store.new
    path = File.join(@dir, "snapshots", "a.png")
    check = ->(**options) { Syrma::Visual.check_screenshot(session, store: store, path: path, **options) }
    assert_equal [:created, :matched], [check.call, check.call]
    pixels = session.screenshot
    pixels.setbyte(0, 0x80 + 3)
    pixels.setbyte(4 * 7 + 1, 0x80 - 2)
    Zaniah::PNG.write(path, 10, 10, pixels)
    assert_raises(Syrma::SnapshotMismatch) { check.call }
    assert_equal :matched, check.call(threshold: 3)
    assert_equal :matched, check.call(max_diff_pixels: 1)
    assert_equal :matched, check.call(max_diff_pixels: 1, max_diff_ratio: 0.01)
    error = assert_raises(Syrma::SnapshotMismatch) { check.call(max_diff_pixels: 1, max_diff_ratio: 0.009) }
    assert_match(/a\.png 1 differing pixels \(1\.0%\)/, error.message)
    refute_match(/Font|Artifacts/, error.message)
    assert_match(/ 2 differing/, assert_raises(Syrma::SnapshotMismatch) { check.call(threshold: 1) }.message)
    [{max_diff_pixels: -1}, {max_diff_pixels: 1.0}, {max_diff_ratio: 1.1}, {max_diff_ratio: -0.1}, {max_diff_ratio: "1"}].each do |options|
      assert_raises(ArgumentError, options.inspect) { check.call(**options) }
    end

    meta = path.sub(".png", ".meta.json")
    File.write(meta, JSON.generate(JSON.parse(File.read(meta)).merge("fonts" => ["other"])))
    assert_match(/Font configuration differs/, assert_raises(Syrma::SnapshotMismatch) { check.call }.message)
    File.delete(meta)
    assert_raises(Syrma::SnapshotMismatch) { check.call }

    Zaniah::PNG.write(path, 5, 20, pixels)
    artifacts = File.join(@dir, "artifacts", "x")
    error = assert_raises(Syrma::SnapshotMismatch) { check.call(artifacts: artifacts, max_diff_pixels: 1_000) }
    assert_match(/size mismatch: expected 5x20, got 10x10\n  Artifacts: #{Regexp.escape(artifacts)}/, error.message)
    assert_equal ["actual.png", "expected.png"], Dir.children(artifacts).sort
    ENV["SYRMA_UPDATE_SNAPSHOTS"] = "1"
    assert_equal [:updated, :matched], [check.call, check.call]
    assert File.exist?(meta)
    ENV["CI"] = "1"
    File.delete(path)
    assert_equal :created, check.call
    ENV.delete("SYRMA_UPDATE_SNAPSHOTS")
    File.delete(path)
    assert_raises(Syrma::SnapshotMissing) { check.call }
  ensure
    session&.close
  end
end

class ComparisonTest < Minitest::Test
  def test_differences_follow_the_threshold_in_every_channel
    random = Random.new(1)
    expected = Array.new(6 * 5 * 4) { random.rand(256) }
    actual = expected.map { |value| random.rand(4).zero? ? (value + random.rand(-20..20)).clamp(0, 255) : value }
    [0, 5, 10.5, 255].each do |threshold|
      result = Syrma::Comparator.new(threshold: threshold).compare(6, 5, expected.pack("C*"), actual.pack("C*"))
      different = expected.each_slice(4).zip(actual.each_slice(4)).map { |left, right| left.zip(right).any? { |a, b| (a - b).abs > threshold } }
      assert_equal different.count(true), result.diff_pixels
      assert_equal different.count(true) / 30.0, result.ratio
      image = result.diff_image.bytes.each_slice(4).to_a
      different.each_with_index do |changed, index|
        next assert_equal [255, 0, 0, 255], image[index] if changed

        # What did not change stays visible as a pale grey.
        assert_equal 1, image[index].first(3).uniq.length
        assert_includes 170..255, image[index][0]
        assert_equal 255, image[index][3]
      end
    end
    [-1, 256, nil, "1"].each { |threshold| assert_raises(ArgumentError) { Syrma::Comparator.new(threshold: threshold) } }
    assert_raises(ArgumentError) { Syrma::Comparator.new.compare(1, 1, "abcd", "abc") }
    assert_raises(ArgumentError) { Syrma::Comparator.new.compare(2, 1, "abcd", "abcd") }
  end

  def test_crops_and_masks_follow_the_bounds
    source = (0...7 * 5).to_a
    pixels = source.pack("N*")
    [[1, 1, 3, 2], [0, 0, 7, 5], [-3, -2, 5, 4], [5, 3, 9, 9], [1.4, 1.6, 2.2, 1.1]].each do |x, y, width, height|
      bounds = Zaniah::Bounds.new(x, y, width, height)
      columns = (0...7).select { |column| column + 1 > x && column < x + width }
      rows = (0...5).select { |row| row + 1 > y && row < y + height }
      wanted = rows.flat_map { |row| columns.map { |column| row * 7 + column } }
      cropped_width, cropped_height, cropped = Syrma::Visual::Image.crop(pixels, 7, 5, bounds)
      assert_equal [columns.length, rows.length, wanted], [cropped_width, cropped_height, cropped.unpack("N*")]
      masked = Syrma::Visual::Image.mask!(pixels.dup, 7, 5, bounds, color: [0, 0, 1, 0]).unpack("N*")
      assert_equal source.map { |value| wanted.include?(value) ? 256 : value }, masked
    end
    [[8, 1, 2, 2], [1, 6, 2, 2], [-4, 0, 3, 3], [1, 1, 0, 1], [1, 1, 1, 0]].each do |values|
      bounds = Zaniah::Bounds.new(*values)
      assert_raises(ArgumentError, values.inspect) { Syrma::Visual::Image.crop(pixels, 7, 5, bounds) }
      assert_equal pixels, Syrma::Visual::Image.mask!(pixels.dup, 7, 5, bounds), values.inspect
    end
  end
end

class CodegenOperationsTest < Minitest::Test
  I = Zaniah::Input
  At = ->(x, y) { Zaniah::Point.new(x, y) }

  def operations(*events)
    lines = events.map { |event, target| Syrma::EventCodec.dump(event, t: 0, target: target) }
    Syrma::Codegen.generate(lines)[/def test_recorded_flow\n(.*?)\n  end/m, 1].lines.map(&:strip)[0..-2]
  end

  def click(x = 1, y = 2, button: :left, modifiers: [], count: 1, target: nil, up: [x, y])
    [[I::MouseDown.new(At.(x, y), button, modifiers, count), target], [I::MouseUp.new(At.(*up), button, modifiers)]]
  end

  def test_each_event_becomes_one_operation
    {
      [[I::KeyDown.new("ctrl-s", false)], [I::KeyUp.new("ctrl-s")]] => 'ui.press("ctrl-s")',
      [[I::ScrollWheel.new(At.(1, 2), At.(3, -4), nil, [])]] => "ui.scroll([1, 2], dx: 3, dy: -4)",
      [[I::ScrollWheel.new(At.(1, 2), At.(0, 5), nil, ["shift"])]] => "ui.scroll([1, 2], dx: 0, dy: 5, modifiers: #{["shift"].inspect})",
      [[I::Composition.new("か", [0, 1])]] => 'ui.compose("か", selection: [0, 1])',
      [[I::FileDrop.new(["a b", "c"], At.(5, 6))]] => 'ui.drop_files(["a b", "c"], at: [5, 6])',
      [[I::MouseMove.new(At.(1, 1), [])]] => nil,
      click => "ui.click([1, 2])",
      click(count: 2) => "ui.double_click([1, 2])",
      click(count: 3) => "ui.click([1, 2], count: 3)",
      click(button: :right) => "ui.right_click([1, 2])",
      click(button: :right, count: 2) => "ui.double_click([1, 2], button: :right)",
      click(button: :middle, modifiers: ["alt"]) => "ui.click([1, 2], button: :middle, modifiers: #{["alt"].inspect})",
      click(target: {"test_id" => "x"}) => 'ui.find(test_id: "x").click',
      click(target: {"test_id" => "x", "index" => 1}) => 'ui.find(test_id: "x").nth(1).click',
      click(target: {"text" => "Go"}, button: :right) => 'ui.button("Go").right_click',
      click(target: {"text" => "Go"}, modifiers: ["alt"]) => "ui.click(ui.button(\"Go\"), modifiers: #{["alt"].inspect})",
      click(target: {"text" => ""}) => "ui.click([1, 2])",
      click(up: [4, 4]) => "ui.click([1, 2])",
      click(up: [5, 2]) => "ui.drag([1, 2], [5, 2])",
      click(up: [1, 6], target: {"test_id" => "x"}, button: :middle) => 'ui.drag(ui.find(test_id: "x"), [1, 6], button: :middle)',
      click.first(1) => "ui.click([1, 2])"
    }.each { |events, operation| assert_equal [operation].compact, operations(*events), events.inspect }
  end

  def test_the_release_of_the_same_button_ends_a_drag
    down = [I::MouseDown.new(At.(0, 0), :left, [], 1)]
    other = [I::MouseUp.new(At.(50, 0), :right, [])]
    same = [I::MouseUp.new(At.(10, 0), :left, [])]
    assert_equal ["ui.drag([0, 0], [10, 0])"], operations(down, other, same)
    assert_equal ["ui.click([0, 0])"], operations(down, other)
  end

  def test_typing_is_joined_until_something_else_happens
    text = ->(value) { [I::TextInput.new(value)] }
    key = ->(value) { [I::KeyDown.new(value, false)] }
    assert_equal ['ui.type("ab")', 'ui.press("enter")', 'ui.type("c")'], operations(key.("a"), text.("a"), key.("b"), text.("b"), key.("enter"), key.("c"), text.("c"))
    assert_equal ['ui.type("a")', "ui.click([1, 2])", 'ui.type("b")'], operations(text.("a"), *click, text.("b"))
    assert_equal ['ui.compose("x", selection: nil)', 'ui.commit("y")', 'ui.type("z")'], operations([I::Composition.new("x", nil)], text.("y"), text.("z"))
    assert_empty operations
  end

  def test_only_the_first_half_of_a_double_click_is_replaced
    assert_equal ["ui.double_click([1, 2])"], operations(*click, *click(count: 2))
    # The pointer can move a little between the two.
    assert_equal ["ui.double_click([1, 2])"], operations(*click(2, 2), *click(count: 2))
    assert_equal ["ui.drag([1, 2], [30, 2])", "ui.double_click([1, 2])"], operations(*click(up: [30, 2]), [Zaniah::Input::KeyUp.new("a")], *click, *click(count: 2))
    assert_equal ["ui.click([1, 2])", 'ui.press("a")', "ui.double_click([1, 2])"], operations(*click, [I::KeyDown.new("a", false)], *click(count: 2))
  end
end

class CodecTest < Minitest::Test
  def test_records_hold_time_type_fields_and_target
    event = Zaniah::Input::MouseDown.new(Zaniah::Point.new(1, 2), :left, ["alt"], 1)
    assert_equal({"t" => 2.0, "type" => "MouseDown", "fields" => {"position" => {"x" => 1, "y" => 2}, "button" => "left", "modifiers" => ["alt"], "click_count" => 1}},
      JSON.parse(Syrma::EventCodec.dump(event, t: 2)))
    assert_equal({"text" => "a"}, JSON.parse(Syrma::EventCodec.dump(event, t: 2, target: {"text" => "a"}))["target"])
    scroll = Zaniah::Input::ScrollWheel.new(Zaniah::Point.new(1, 2), Zaniah::Point.new(0, 1), :began, [])
    assert_equal :began, Syrma::EventCodec.load(Syrma::EventCodec.dump(scroll, t: 0)).phase
  end

  def test_broken_records_are_refused
    {"[]" => /JSON object/, "1" => /JSON object/, '{"type":"KeyUp"}' => /Missing fields/, '{"type":"KeyUp","fields":[]}' => /Missing fields/,
      '{"type":"KeyUp","fields":{}}' => /Missing field: keystroke/, '{"fields":{}}' => /Unknown event type/, "{" => /Invalid JSON/}.each do |line, message|
      assert_match message, assert_raises(ArgumentError, line) { Syrma::EventCodec.load(line) }.message
    end
  end

  def test_the_event_log_keeps_the_latest_events
    log = Syrma::EventLog.new(limit: 3)
    assert_nil log.last
    5.times { |index| log.add(index, "w", :"e#{index}") }
    assert_equal %i[e2 e3 e4], log.map(&:input)
    assert_equal({frame: 4, window: "w", input: :e4}, log.last.to_h)
    assert_equal %i[e3 e4], log.last(2).map(&:input)
  end
end
