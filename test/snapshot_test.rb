# frozen_string_literal: true

require_relative "test_helper"
require "tmpdir"
require "minitest/mock"

class ScreenshotTest < Minitest::Test
  include Syrma::Minitest

  def setup
    @dir = Dir.mktmpdir("syrma-test")
    @environment = ENV.to_h.slice("SYRMA_SNAPSHOT_DIR", "SYRMA_ARTIFACTS", "SYRMA_UPDATE_SNAPSHOTS", "CI")
    ENV["SYRMA_SNAPSHOT_DIR"] = File.join(@dir, "snapshots")
    ENV["SYRMA_ARTIFACTS"] = File.join(@dir, "artifacts")
    ENV.delete("SYRMA_UPDATE_SNAPSHOTS")
    ENV.delete("CI")
    zaniah_session(width: 200, height: 240) { |window| CounterApp.mount(window) }
  end

  def teardown
    %w[SYRMA_SNAPSHOT_DIR SYRMA_ARTIFACTS SYRMA_UPDATE_SNAPSHOTS CI].each do |key|
      @environment.key?(key) ? ENV[key] = @environment[key] : ENV.delete(key)
    end
    FileUtils.remove_entry(@dir) if File.exist?(@dir)
  end

  def golden(name = "counter", extension = "png")
    Dir[File.join(@dir, "snapshots", "**", "#{name}.#{extension}")].first
  end

  def test_create_match_mismatch_and_update
    _output, warning = capture_io { assert_screenshot "counter" }
    assert_match(/created snapshot/, warning)
    assert File.exist?(golden.sub(".png", ".meta.json"))
    assert_screenshot "counter"

    ui.test_id("inc").click
    error = assert_raises(Minitest::Assertion) { assert_screenshot "counter" }
    assert_match(/\d+ differing pixels/, error.message)
    artifacts = Dir[File.join(@dir, "artifacts", "**", "diff.png")].first
    assert artifacts
    assert File.exist?(File.join(File.dirname(artifacts), "expected.png"))
    assert File.exist?(File.join(File.dirname(artifacts), "actual.png"))
    Syrma::Diagnostics.write(ui, File.dirname(artifacts), message: error.message)
    summary = File.read(File.join(File.dirname(artifacts), "summary.md"), encoding: "UTF-8")
    assert_includes summary, "[diff.png](diff.png)"

    ENV["SYRMA_UPDATE_SNAPSHOTS"] = "1"
    capture_io { assert_screenshot "counter" }
    ENV.delete("SYRMA_UPDATE_SNAPSHOTS")
    assert_screenshot "counter"
  end

  def test_region_and_mask
    bounds = ui.test_id("inc").resolve.bounds
    assert_screenshot "region", region: ui.test_id("inc")
    width, height, = Zaniah::PNG.decode(File.binread(golden("region")))
    assert_equal [bounds.right.ceil - bounds.x.floor, bounds.bottom.ceil - bounds.y.floor], [width, height]
    assert_screenshot "masked", mask: [ui.test_id("label")]
    ui.test_id("inc").click
    assert_screenshot "masked", mask: [ui.test_id("label")]
  end

  def test_screenshots_are_independent_and_static_frames_are_rendered_once
    before = ui.screenshot
    ui.test_id("inc").click
    after = ui.screenshot
    refute_equal before, after

    after.clear
    ui.window.device.stub(:render, ->(*) { flunk "rendered an unchanged frame again" }) do
      assert_equal 200 * 240 * 4, ui.screenshot.bytesize
    end
    ui.resize(100, 50)
    assert_equal 100 * 50 * 4, ui.screenshot.bytesize
  end

  def test_region_outside_the_window_and_invalid_threshold_are_reported
    error = assert_raises(ArgumentError) { assert_screenshot "outside", region: Zaniah::Bounds.new(900, 900, 5, 5) }
    assert_match(/region/, error.message)
    capture_io { assert_screenshot "counter" }
    assert_raises(ArgumentError) { assert_screenshot "counter", threshold: -1 }
  end

  def test_text_snapshots_need_an_existing_file_on_ci
    ENV["CI"] = "true"
    assert_match(/Snapshot not found: .*tree\.tree\.txt/, assert_raises(Minitest::Assertion) { assert_tree_snapshot "tree" }.message)
    ENV["SYRMA_UPDATE_SNAPSHOTS"] = "1"
    _, warning = capture_io { assert_tree_snapshot "tree", root: ui.test_id("inc"), attributes: [:test_id] }
    assert_match(/created snapshot: .*tree\.tree\.txt/, warning)
    assert_equal "div @inc\n  text\n", File.read(golden("tree", "tree.txt"))
    _, warning = capture_io { assert_tree_snapshot "tree", root: ui.test_id("inc").resolve, attributes: [:test_id] }
    assert_match(/updated snapshot/, warning)
    ENV.delete("SYRMA_UPDATE_SNAPSHOTS")
    _, warning = capture_io { assert_tree_snapshot "tree", root: ui.test_id("inc"), attributes: [:test_id] }
    assert_empty warning
    assert_includes golden("tree", "tree.txt"), File.join("snapshot_test", "ScreenshotTest")
  end

  def test_images_without_text_are_announced
    session = zaniah_session(width: 20, height: 20, text: :none) { |window| window.draw { Zaniah::Div.new } }
    _, warning = capture_io { assert_screenshot "plain", session: session }
    assert_match(/text: :none does not render text/, warning)
    _, warning = capture_io { assert_screenshot "counter", session: @zaniah_sessions.first }
    refute_match(/does not render/, warning)
  end

  def test_missing_golden_fails_on_ci_and_names_are_safe
    ENV["CI"] = "true"
    error = assert_raises(Minitest::Assertion) { assert_screenshot "missing" }
    assert_match(/Snapshot not found/, error.message)
    assert_raises(ArgumentError) { assert_screenshot "../escape" }
  end

  def test_tree_and_terminal_snapshots
    assert_tree_snapshot "tree"
    assert File.exist?(golden("tree", "tree.txt"))
    assert_tree_snapshot "tree"
    ui.test_id("inc").click
    assert_raises(Minitest::Assertion) { assert_tree_snapshot "tree" }
    ENV["SYRMA_UPDATE_SNAPSHOTS"] = "1"
    assert_tree_snapshot "tree"
    ENV.delete("SYRMA_UPDATE_SNAPSHOTS")
    assert_tree_snapshot "tree"

    terminal = zaniah_session(backend: :tui, width: 160, height: 60) do |window|
      window.draw { Zaniah::Text.new("Terminal") }
    end
    assert_terminal_snapshot "terminal", session: terminal
    assert File.exist?(golden("terminal", "term.txt"))
    terminal.window.draw { Zaniah::Text.new("Changed") }
    terminal.window.request_frame
    assert_raises(Minitest::Assertion) { assert_terminal_snapshot "terminal", session: terminal }
    ENV["SYRMA_UPDATE_SNAPSHOTS"] = "1"
    assert_terminal_snapshot "terminal", session: terminal
  ensure
    ENV.delete("SYRMA_UPDATE_SNAPSHOTS")
  end
end

class VisualImageTest < Minitest::Test
  def test_crop_clamps_and_mask_fills
    pixels = (0...4 * 3).flat_map { |value| [value, value, value, 255] }.pack("C*")
    width, height, cropped = Syrma::Visual::Image.crop(pixels, 4, 3, Zaniah::Bounds.new(-2, 1, 5, 3))
    assert_equal [3, 2, 24], [width, height, cropped.bytesize]
    Syrma::Visual::Image.mask!(pixels, 4, 3, Zaniah::Bounds.new(1, 1, 2, 1))
    assert_equal [255, 0, 255, 255], pixels.byteslice((1 * 4 + 1) * 4, 4).bytes
  end
end

class ComparatorTest < Minitest::Test
  def test_counts_and_marks_only_pixels_over_the_threshold
    expected = [10, 20, 30, 255].pack("C4") * 12
    actual = expected.dup
    actual.setbyte(4 * 5, 12)
    actual.setbyte(4 * 6 + 2, 33)
    actual.setbyte(4 * 11 + 3, 0)
    result = Syrma::Comparator.new(threshold: 2).compare(4, 3, expected, actual)

    assert_equal 2, result.diff_pixels
    marked = result.diff_image.unpack("N*").each_index.select { |index| result.diff_image.unpack("N*")[index] == 0xff0000ff }
    assert_equal [6, 11], marked
    assert_equal 0, Syrma::Comparator.new.compare(4, 3, expected, expected).diff_pixels
  end
end

class DiagnosticsTest < Minitest::Test
  def test_directories_keep_non_latin_names_apart_and_fit_the_file_system
    japanese = %w[保存できる 削除できる].map { |name| Syrma::Diagnostics.dir_for("画面", name) }
    assert_equal 2, japanese.uniq.length
    long = ["a", "b"].map { |suffix| File.basename(Syrma::Diagnostics.dir_for("X", "保存" * 200 + suffix)) }
    assert_equal 2, long.uniq.length
    assert long.all? { |name| name.bytesize <= 150 && name.valid_encoding? }
    assert_equal "test_a_b", File.basename(Syrma::Diagnostics.dir_for("X", "test a/b"))
  end

  def test_artifacts_describe_what_was_on_screen
    Dir.mktmpdir("syrma-diagnostics") do |dir|
      read = ->(name) { File.read(File.join(dir, name), encoding: "UTF-8") }
      session = Syrma::Session.new(width: 120, height: 80, text: :none) { |window| CounterApp.mount(window) }
      session.test_id("inc").hover
      assert_equal dir, Syrma::Diagnostics.write(session, dir, message: "What went wrong")
      assert_equal %w[events.log hits.txt screenshot.png summary.md text_runs.txt tree.txt], Dir.children(dir).sort
      assert_equal [120, 80, session.screenshot], Zaniah::PNG.decode(File.binread(File.join(dir, "screenshot.png")))
      assert_equal Syrma::TreeFormat.dump(session.tree.root), read.("tree.txt")
      inc = session.test_id("inc").resolve
      box = "[#{inc.bounds.x},#{inc.bounds.y} #{inc.bounds.width}x#{inc.bounds.height}]"
      assert_includes read.("hits.txt").lines(chomp: true).map { |line| line.sub(/\A\d+: /, "") }, "#{box} #{inc.inspect}"
      assert_equal (0...read.("hits.txt").lines.length).map(&:to_s), read.("hits.txt").lines.map { |line| line[/\A\d+/] }
      assert_match(/^[\d.]+,[\d.]+ \S+ "Count: 0"$/, read.("text_runs.txt"))
      assert_match(/\Aframe=\d+ window=.* .*MouseMove/, read.("events.log"))
      summary = read.("summary.md")
      assert_includes summary, "# #{File.basename(dir)}\n\nWhat went wrong\n"
      assert_includes summary, "- window 120x80, frame #{session.tree.frame}\n"
      assert_includes summary, "- [screenshot.png](screenshot.png) / [tree.txt](tree.txt) / [hits.txt](hits.txt) / [text_runs.txt](text_runs.txt) / [events.log](events.log)\n"

      terminal = Syrma::Session.new(backend: :tui, width: 160, height: 40) { |window| window.draw { Zaniah::Text.new("In a terminal") } }
      Syrma::Diagnostics.write(terminal, dir)
      assert_includes read.("terminal.txt"), "In a terminal"
      assert_includes read.("summary.md"), "[terminal.txt]"

      _, warning = capture_io { assert_nil Syrma::Diagnostics.write(Object.new, dir) }
      assert_match(/syrma: failed to write diagnostics: NoMethodError/, warning)
    ensure
      session&.close
      terminal&.close
    end
  end

  def test_the_directory_comes_from_the_environment_or_the_configuration
    old = ENV.delete("SYRMA_ARTIFACTS")
    assert_equal File.join(Syrma.configuration.artifacts_dir, "A__B", "c"), Syrma::Diagnostics.dir_for("A::B", "c")
    ENV["SYRMA_ARTIFACTS"] = "elsewhere"
    assert_equal File.join("elsewhere", "A", "c"), Syrma::Diagnostics.dir_for("A", "c")
    [150, 151].each { |length| assert_equal length == 150, Syrma::Diagnostics.sanitize("a" * length) == "a" * length }
  ensure
    old ? ENV["SYRMA_ARTIFACTS"] = old : ENV.delete("SYRMA_ARTIFACTS")
  end

  def test_failed_test_writes_artifacts
    Dir.mktmpdir("syrma-diagnostics") do |dir|
      script = File.join(dir, "failing_test.rb")
      File.write(script, <<~RUBY, encoding: "UTF-8")
        require_relative #{File.expand_path("test_helper", __dir__).dump}
        class FailingUiTest < Minitest::Test
          include Syrma::Minitest
          def test_boom
            zaniah_session(width: 160, height: 100, timeout: 0.03) { |window| CounterApp.mount(window) }
            ui.test_id("inc").click
            assert_ui_text "Count: 99"
          end
        end
      RUBY
      env = {
        "SYRMA_ARTIFACTS" => File.join(dir, "out"),
        "RUBYLIB" => [File.expand_path("../lib", __dir__), ENV["RUBYLIB"]].compact.join(File::PATH_SEPARATOR)
      }
      output = IO.popen(env, [RbConfig.ruby, script], err: [:child, :out], external_encoding: "UTF-8", &:read)
      assert_match(/1 failures/, output)
      artifact_dir = File.join(dir, "out", "FailingUiTest", "test_boom")
      %w[screenshot.png tree.txt hits.txt text_runs.txt events.log summary.md].each do |file|
        assert File.exist?(File.join(artifact_dir, file)), "#{file} is missing"
      end
      assert_match(/div @inc/, File.read(File.join(artifact_dir, "tree.txt"), encoding: "UTF-8"))
      assert_match(/MouseDown/, File.read(File.join(artifact_dir, "events.log"), encoding: "UTF-8"))
      assert_match(/Count: 99/, File.read(File.join(artifact_dir, "summary.md"), encoding: "UTF-8"))
    end
  end
end
