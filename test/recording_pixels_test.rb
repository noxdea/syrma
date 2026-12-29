# frozen_string_literal: true

require_relative "test_helper"
require "tmpdir"

# Compares recorded pixels with plain descriptions of what they should show.
class RecordingPixelsTest < Minitest::Test
  Z = Zaniah
  WIDTH = 64
  HEIGHT = 56

  def setup
    @session = Syrma::Session.new(width: WIDTH, height: HEIGHT, text: :none) do |window|
      window.draw do
        Z::Div.new.w_full.h_full.flex_col.bg("#336699")
          .child(Z::Div.new.w(20).h(10).bg("#cc2200").test_id("a").on_click {})
          .child(Z::Div.new.w(30).h(20).bg("#00aa44").test_id("b").on_click {})
      end
    end
    @plain = pixels(@session.record(fps: 10, &:frame).frames.last)
  end

  def teardown
    @session&.close
  end

  def pixels(frame, width = WIDTH) = frame.rgba.unpack("N*").each_slice(width).to_a
  def record(**options, &block) = pixels(@session.record(fps: 10, **options, &block).frames.last, (WIDTH * options.fetch(:scale, 1)).round)

  def mix(below, above, alpha)
    channels = [24, 16, 8].map { |shift| (((above >> shift) & 255) * alpha + ((below >> shift) & 255) * (255 - alpha)).fdiv(255).round }
    (channels[0] << 24) | (channels[1] << 16) | (channels[2] << 8) | 255
  end

  def expect(expected, actual, note = nil)
    wrong = expected.each_with_index.flat_map { |row, y| row.each_index.reject { |x| row[x] == actual[y][x] }.map { |x| [x, y] } }
    assert_equal [expected.length, []], [actual.length, wrong.first(5)], note
  end

  def each_pixel(source = @plain) = source.each_with_index.map { |row, y| row.each_with_index.map { |pixel, x| yield(pixel, x, y) } }

  def test_a_highlight_dims_all_but_its_target
    random = Random.new(3)
    boxes = [[10, 10, 20, 20], [0, 0, WIDTH, HEIGHT], [-5, -5, 20, 12], [50, 40, 40, 40], [-20, 10, 10, 10], [80, 10, 5, 5], [5, -20, 9, 9], [5, 70, 9, 9]] +
      Array.new(12) { [random.rand(-10..60), random.rand(-10..50), random.rand(5..50), random.rand(5..50)] }
    boxes.each do |x, y, width, height|
      actual = record { |recording| recording.highlight(Z::Bounds.new(x, y, width, height), padding: 1, duration: 1).frame }
      columns = (x - 1)...(x + width + 1)
      rows = (y - 1)...(y + height + 1)
      expected = each_pixel do |pixel, column, row|
        next mix(pixel, 0, 166) unless columns.cover?(column) && rows.cover?(row)

        edge = [column - columns.begin, columns.end - 1 - column, row - rows.begin, rows.end - 1 - row].min < 2
        edge ? 0xffc000ff : pixel
      end
      expect expected, actual, [x, y, width, height].inspect
    end
  end

  def test_a_highlight_takes_a_locator_a_node_or_bounds_and_ends
    target = @session.test_id("b")
    frames = [target, target.resolve, target.resolve.bounds].map { |value| record { |recording| recording.highlight(value).frame } }
    assert_equal 1, frames.uniq.length
    bounds = target.resolve.bounds
    assert_equal 0xffc000ff, frames[0][bounds.y][bounds.right + 7]
    assert_equal @plain, record { |recording| recording.highlight(target, duration: 0.3).pause(0.3) }
    refute_equal @plain, record { |recording| recording.highlight(target, duration: 0.31).pause(0.3) }
  end

  def test_the_cursor_points_at_the_last_position
    art = Syrma::Recording::CURSOR
    [1, 2].each do |scale|
      plain = record(scale: scale, &:frame)
      actual = record(scale: scale) { |recording| recording.cursor.click_slowly(@session.test_id("b"), approach: 0.1) }
      left, top = @session.test_id("b").resolve.center.then { |point| [point.x * scale, point.y * scale] }
      expected = each_pixel(plain) do |pixel, x, y|
        inside = x >= left && y >= top
        {"X" => 0x000000ff, "o" => 0xffffffff}.fetch(inside ? art[((y - top) / scale).floor]&.[](((x - left) / scale).floor) : nil, pixel)
      end
      expect expected, actual, "scale #{scale}"
    end
    # The point is black, and the body is white and filled.
    assert_equal ["X", "XX", "XoX", "XooX"], art.first(4).map { |row| row.delete(".") }
    assert_equal @plain, record { |recording| recording.cursor.cursor(visible: false).frame }
    assert_equal @plain, record(chrome: {cursor: false}, &:frame)
    # It is cut off at the edges.
    edge = record(chrome: {cursor: true}) { |recording| recording.drag_slowly([1, 1], [WIDTH - 2, HEIGHT - 2], duration: 0.1) }
    assert_equal [0x000000ff, 0x000000ff], [edge[HEIGHT - 2][WIDTH - 2], edge[HEIGHT - 1][WIDTH - 1]]
  end

  def glyph(character) = Syrma::Recording::FONT.fetch(character)

  def text_at?(text, left, top, x, y, scale)
    column = (x - left).div(6 * scale)
    return false if x < left || y < top || column >= text.length || text[column] == " "

    glyph(text[column])[(y - top) / scale]&.[]((x - left - column * 6 * scale) / scale) == "1"
  end

  def test_captions_without_fonts_are_small_capitals_on_a_bar
    {bottom: HEIGHT - 48, top: 0}.each do |position, top|
      actual = record { |recording| recording.caption("To 1.", position: position).frame }
      expected = each_pixel do |pixel, x, y|
        next pixel unless (top...top + 48).cover?(y)

        text_at?("TO 1.", 12, top + 16, x, y, 1) ? 0xffffffff : mix(pixel, 0, 190)
      end
      expect expected, actual, position
    end
    assert_equal record { |recording| recording.caption("x").frame }, record { |recording| recording.caption("x", position: :bottom).frame }
    # Text that is too long is cut off, and unknown characters are shown as boxes.
    assert_equal record { |recording| recording.caption("AAAAAAAAA").frame }, record { |recording| recording.caption("A" * 40).frame }
    refute_equal record { |recording| recording.caption("é").frame }, record { |recording| recording.caption(" ").frame }
    assert_equal @plain, record { |recording| recording.caption("a", duration: 0.2).pause(0.2) }
    refute_equal @plain, record { |recording| recording.caption("a", duration: 0.21).pause(0.2) }
  end

  def test_keycaps_show_the_last_key
    [["a", 28], ["b", 28], ["esc", 50]].each do |key, box|
      actual = record(chrome: {keycaps: true}) { |recording| recording.press_slowly("x", key, hold: 0.1, gap: 0.1) }
      top = HEIGHT - 42
      expected = each_pixel do |pixel, x, y|
        next pixel unless (12...12 + box).cover?(x) && (top...top + 28).cover?(y)

        text_at?(key.upcase, 20, top + 7, x, y, 2) ? 0xffffffff : mix(pixel, 0x1e1e1eff, 220)
      end
      expect expected, actual, key
    end
    assert_equal @plain, record { |recording| recording.press_slowly("a") }
    assert_equal @plain, record(chrome: {keycaps: true}) { |recording| recording.press_slowly("a", hold: 1.1, gap: 0.1) }
    refute_equal @plain, record(chrome: {keycaps: true}) { |recording| recording.press_slowly("a", hold: 1.0, gap: 0.1) }
    refute_equal @plain, record { |recording| recording.keycaps(duration: 2).press_slowly("a", hold: 1.8, gap: 0.1) }
    assert_equal @plain, record { |recording| recording.keycaps(duration: 0.1).press_slowly("a", hold: 0.1, gap: 0.1) }
    assert_equal @plain, record(chrome: {keycaps: true}) { |recording| recording.keycaps(visible: false).press_slowly("a") }
    typed = record(chrome: {keycaps: true}) { |recording| recording.type_humanly("ba", cps: 10, jitter: 0) }
    assert_equal record(chrome: {keycaps: true}) { |recording| recording.press_slowly("a", hold: 0.1, gap: 0) }, typed
  end

  def test_zoom_enlarges_around_its_target
    actual = first_frame { |recording| recording.zoom(Z::Bounds.new(23, 17, 4, 6), scale: 2, duration: 0.3) }
    expected = each_pixel { |_, x, y| @plain[(20 + (y - 28) / 2.0).round][(25 + (x - 32) / 2.0).round] }
    expect expected, actual
    # Near an edge the centre moves, so that nothing outside the window is shown.
    corner = first_frame { |recording| recording.zoom(Z::Bounds.new(60, 0, 2, 2), scale: 2, duration: 0.3) }
    expect each_pixel { |_, x, y| @plain[(14 + (y - 28) / 2.0).round][(48 + (x - 32) / 2.0).round] || 0 }, corner
    small = first_frame { |recording| recording.zoom(Z::Bounds.new(30, 26, 4, 4), scale: 0.5, duration: 0.3) }
    assert_equal 0, small[0][0]
    assert_equal @plain[28][32], small[28][32]
    assert_equal @plain[0][0], small[14][16]
    assert_equal 0, small[13][16]
    assert_equal 0, small[14][15]
    [0, -1].each { |scale| assert_raises(ArgumentError) { record { |recording| recording.zoom(Z::Bounds.new(0, 0, 1, 1), scale: scale) } } }
    assert_equal @plain, record { |recording| recording.zoom(@session.test_id("a"), duration: 0.2).pause(0.1) }
  end

  def first_frame(&block) = pixels(@session.record(fps: 10, &block).frames.first)

  def test_chrome_follows_the_zoom
    actual = first_frame do |recording|
      recording.highlight(Z::Bounds.new(20, 20, 10, 10), padding: 0, duration: 5)
      recording.zoom(Z::Bounds.new(20, 20, 10, 10), scale: 2, duration: 0.3)
    end
    gold = actual.each_with_index.flat_map { |row, y| row.each_index.select { |x| row[x] == 0xffc000ff }.map { |x| [x, y] } }
    assert_equal [[22, 41], [18, 37]], gold.transpose.map(&:minmax)
  end

  def test_the_scale_changes_the_size_of_the_frames
    {2 => [128, 112], 0.5 => [32, 28], 0.001 => [1, 1]}.each do |scale, (width, height)|
      result = @session.record(fps: 10, scale: scale, &:frame)
      assert_equal width * height * 4, result.frames.last.rgba.bytesize
      assert_equal [width, height], [result.animation.width, result.animation.height]
    end
    assert_equal @plain, record(scale: 2, &:frame).each_slice(2).map { |rows| rows.first.each_slice(2).map(&:first) }
  end
end

class RecordingInputTest < Minitest::Test
  Z = Zaniah

  def setup
    @session = Syrma::Session.new(width: 300, height: 220, text: :none) { |window| @state = WidgetsApp.mount(window) }
  end

  def teardown
    @session&.close
  end

  def inputs(type) = @session.event_log.map(&:input).grep(type)
  def record(**options, &block) = @session.record(fps: 10, **options, &block)

  def test_a_drag_moves_in_even_steps
    start = @session.test_id("knob").resolve.center
    result = record { |recording| assert_same recording, recording.drag_slowly(@session.test_id("knob"), [start.x + 40, start.y + 8], duration: 0.4) }
    moves = inputs(Z::Input::MouseMove).map(&:position)
    assert_equal (0..4).map { |step| [start.x + step * 10, start.y + step * 2] }, moves.map { |point| [point.x, point.y] }
    assert_equal [start, moves.last], [inputs(Z::Input::MouseDown).first.position, inputs(Z::Input::MouseUp).first.position]
    assert_equal start.x + 40, @state[:x]
    assert_equal 400, result.duration_ms
    assert_equal 100, record { |recording| recording.drag_slowly([1, 1], [2, 2], duration: 0) }.duration_ms
  end

  def test_a_scroll_is_spread_over_its_duration
    result = record { |recording| assert_same recording, recording.scroll_smoothly(@session.test_id("list-wrap"), dy: 60, duration: 0.3) }
    assert_equal [20.0, 20.0, 20.0], inputs(Z::Input::ScrollWheel).map { |event| event.delta.y }
    assert_equal 300, result.duration_ms
    assert_equal 100, record { |recording| recording.scroll_smoothly([10, 10], dy: 1, duration: 0) }.duration_ms
  end

  def test_keys_and_clicks_take_their_time
    result = record { |recording| assert_same recording, recording.press_slowly("a", "ctrl-b", hold: 0.2, gap: 0.3) }
    assert_equal %w[a ctrl-b], inputs(Z::Input::KeyDown).map(&:keystroke)
    assert_equal 1_000, result.duration_ms
    assert_equal 660, record { |recording| recording.press_slowly("a", "b") }.duration_ms

    result = record { |recording| assert_same recording, recording.click_slowly([200, 100], button: :right) }
    assert_equal [:right], inputs(Z::Input::MouseDown).map(&:button)
    assert_equal 400, result.duration_ms
  end

  def test_typing_varies_around_its_speed
    exact = record { |recording| recording.type_humanly("añ👩‍👩‍👧b", cps: 10, jitter: 0) }
    assert_equal 400, exact.duration_ms
    assert_equal ["a", "ñ", "👩‍👩‍👧", "b"], inputs(Z::Input::TextInput).map(&:text)
    durations = 6.times.map { |seed| record(seed: seed) { |recording| recording.type_humanly("a" * 10, cps: 10, jitter: 0.5) }.duration_ms }
    assert durations.all? { |duration| duration.between?(500, 1_500) }, durations.inspect
    assert_operator durations.uniq.length, :>, 3
    assert durations.any? { |duration| duration < 1_000 } && durations.any? { |duration| duration > 1_000 }, durations.inspect
    default = record { |recording| recording.type_humanly("a" * 18) }.duration_ms
    assert_includes 750..1_250, default
    [{cps: 0}, {cps: -1}, {jitter: -0.1}, {jitter: 1.1}].each do |options|
      assert_raises(ArgumentError, options.inspect) { record { |recording| recording.type_humanly("a", **options) } }
    end
  end

  def test_frames_follow_the_clock
    result = record { |recording| recording.advance(0.05).advance(0.04).pause(0.01).pause(0.25) }
    assert_equal [350, 300], [result.duration_ms, result.frames.sum(&:delay_ms)]
    assert_raises(ArgumentError) { record { |recording| recording.advance(-0.1) } }
    assert_empty record { |recording| recording.advance(0) }.frames
    assert_equal 3, record(max_frames: 3) { |recording| recording.frame(count: 3) }.frames.sum(&:delay_ms) / 100
  end

  def test_options_are_checked
    [{fps: 0}, {fps: -1}, {scale: 0}, {max_frames: 0}, {fps: "x"}].each { |options| assert_raises(ArgumentError, options.inspect) { @session.record(**options, &:frame) } }
    assert_raises(ArgumentError) { @session.record }
    assert_raises(Syrma::UnsupportedBackend) { @session.record_cast(&:frame) }
    tui = Syrma::Session.new(backend: :tui, width: 80, height: 20) { |window| window.draw { Z::Text.new("x") } }
    assert_raises(ArgumentError) { tui.record_cast }
    real = Syrma::Session.new(backend: :tui, clock: :real, width: 80, height: 20) { |window| window.draw { Z::Text.new("x") } }
    assert_raises(Syrma::Error) { real.record_cast(&:frame) }
  ensure
    [tui, real].compact.each(&:close)
  end

  def test_results_can_be_written_to_files
    Dir.mktmpdir do |dir|
      path = ->(name) { File.join(dir, name) }
      result = record do |recording|
        assert_raises(Syrma::Error) { recording.write_png(path.("none.png")) }
        recording.frame.click_slowly([200, 100]).drag_slowly(@session.test_id("knob"), [250, 100])
        recording.write_png(path.("early.png"))
        recording.write_apng(path.("early.apng"))
        recording.write_gif(path.("early.gif"))
      end
      assert_equal path.("late.png"), result.write_png(path.("late.png"))
      result.write_apng(path.("late.apng"))
      result.write_gif(path.("late.gif"))
      %w[png apng gif].each { |kind| assert_equal File.binread(path.("early.#{kind}")), File.binread(path.("late.#{kind}")), kind }
      assert_equal [300, 220, result.frames.last.rgba], Z::PNG.decode(File.binread(path.("late.png")))
      assert_includes File.binread(path.("late.apng")), "acTL".b
      assert File.binread(path.("late.gif")).start_with?("GIF8")
      assert_raises(Syrma::Error) { result.write_cast(path.("none.cast")) }
      assert_raises(Syrma::Error) { record { nil }.write_png(path.("none.png")) }
    end
  end

  def test_terminal_recordings_can_be_written_to_files
    Dir.mktmpdir do |dir|
      tui = Syrma::Session.new(backend: :tui, width: 160, height: 60) { |window| window.draw { Z::Text.new("TUI") } }
      early = File.join(dir, "early.cast")
      result = tui.record_cast(fps: 10) { |recording| recording.frame.pause(0.1); recording.write_cast(early) }
      late = File.join(dir, "late.cast")
      result.write_cast(late)
      header, *events = File.readlines(late, encoding: "UTF-8").map { |line| JSON.parse(line) }
      assert_equal [2, 20, 3], header.values_at("version", "width", "height")
      assert_match(/TUI/, events.map(&:last).join)
      assert_equal header, JSON.parse(File.readlines(early, encoding: "UTF-8").first)
    ensure
      tui&.close
    end
  end
end
