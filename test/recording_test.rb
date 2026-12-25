# frozen_string_literal: true

require_relative "test_helper"

class RecordingTest < Minitest::Test
  def setup
    @session = Syrma::Session.new(width: 80, height: 40, text: :none) { |window| CounterApp.mount(window) }
  end

  def teardown
    @session&.close
  end

  def test_recording_uses_virtual_time_and_is_repeatable
    first = run_script
    second = run_script
    assert_equal first.frames.map(&:rgba), second.frames.map(&:rgba)
    assert_equal first.frames.map(&:delay_ms), second.frames.map(&:delay_ms)
    assert_equal first.duration_ms, second.duration_ms
  end

  def test_record_rejects_real_clock
    real = Syrma::Session.new(width: 20, height: 20, text: :none, clock: :real) { |window| window.draw { Zaniah::Div.new } }
    assert_raises(Syrma::Error) { real.record { |recording| recording.frame } }
  ensure
    real&.close
  end

  def test_record_rejects_tui_backend
    tui = Syrma::Session.new(backend: :tui, width: 20, height: 20) { |window| window.draw { Zaniah::Text.new("TUI") } }
    assert_raises(Syrma::Error) { tui.record { |recording| recording.frame } }
  ensure
    tui&.close
  end

  def test_record_cast_emits_asciinema_events
    require "wezen"
    tui = Syrma::Session.new(backend: :tui, width: 20, height: 4) { |window| window.draw { Zaniah::Text.new("TUI") } }
    result = tui.record_cast(fps: 10, seed: 42) { |recording| recording.frame; recording.pause(0.2) }

    assert_equal ["resize", "output"], result.cast.events.map { |event| event.kind.to_s }.uniq
    assert_equal 200, result.duration_ms
    assert_equal 0.2, result.cast.events.last.time
    assert_operator Wezen::Cast.encode(width: result.cast.width, height: result.cast.height, events: result.cast.events).bytesize, :<, 100_000
  ensure
    tui&.close
  end

  def test_record_cast_reports_cells_and_every_later_frame
    require "wezen"
    count = 0
    tui = Syrma::Session.new(backend: :tui, width: 160, height: 60) do |window|
      window.draw { Zaniah::Text.new("n=#{count}") }
    end
    result = tui.record_cast(fps: 10) do |recording|
      recording.frame
      3.times do
        count += 1
        tui.window.request_frame
        recording.pause(0.2)
      end
    end

    assert_equal [20, 3], [result.cast.width, result.cast.height]
    assert_equal "20x3", result.cast.events.first.data
    output = result.cast.events.select { |event| event.kind == :output }.map(&:data).join
    assert_equal %w[n=0 n=1 n=2 n=3], output.scan(/n=\d/)
  ensure
    tui&.close
  end

  def test_frame_delays_add_up_to_the_recorded_time
    [12, 30, 60].each do |fps|
      result = @session.record(fps: fps) { |recording| recording.pause(1.0) }
      assert_equal 1000, result.frames.sum(&:delay_ms), "#{fps} fps"
    end
  end

  def test_rates_must_be_finite
    assert_raises(ArgumentError) { @session.record(fps: Float::INFINITY) { |recording| recording.pause(0.1) } }
    assert_raises(ArgumentError) { @session.record(scale: Float::INFINITY) { |recording| recording.frame } }
  end

  def test_chrome_is_opaque_and_highlight_keeps_its_target_visible
    plain = @session.record(fps: 10) { |recording| recording.frame }.frames.first.rgba
    result = @session.record(fps: 10, chrome: {cursor: true}) do |recording|
      recording.highlight(Zaniah::Bounds.new(20, 10, 20, 20), padding: 4, duration: 5)
      recording.caption("a", duration: 5)
      recording.frame
    end
    highlighted = result.frames.last.rgba
    pixel = ->(pixels, x, y) { pixels.byteslice((y * 80 + x) * 4, 4).bytes }

    assert_equal [255], highlighted.unpack("x3C" * (80 * 40)).uniq
    captionless = @session.record(fps: 10) do |recording|
      recording.highlight(Zaniah::Bounds.new(20, 10, 20, 20), padding: 4, duration: 5)
      recording.frame
    end.frames.last.rgba
    assert_equal [255, 192, 0, 255], pixel.call(captionless, 16, 8)
    assert_equal pixel.call(plain, 30, 20), pixel.call(captionless, 30, 20)
    refute_equal pixel.call(plain, 70, 20), pixel.call(captionless, 70, 20)
  end

  def test_keycaps_stay_above_a_bottom_caption
    tall = Syrma::Session.new(width: 80, height: 120, text: :none) { |window| CounterApp.mount(window) }
    bottom_rows = [true, false].map do |keycaps|
      tall.record(fps: 10, chrome: {keycaps: keycaps}) do |recording|
        recording.caption("a", duration: 5)
        recording.type_humanly("x")
        recording.frame
      end.frames.last.rgba.byteslice(72 * 80 * 4..)
    end
    assert_equal(*bottom_rows)
  ensure
    tall&.close
  end

  def test_captions_and_keycaps_use_the_fonts_of_the_window
    session = Syrma::Session.new(width: 160, height: 120, text: :deterministic) { |window| CounterApp.mount(window) }
    rows = lambda do |caption|
      session.record(fps: 10) { |recording| recording.caption(caption, duration: 5).frame }.frames.last.rgba.byteslice(72 * 160 * 4..)
    end
    refute_equal rows.call("Ab, c!"), rows.call("AB, C!")
    refute_equal rows.call("a,b"), rows.call("a!b")
    assert_equal rows.call("a\nb"), rows.call("a b")
    assert_equal rows.call(""), rows.call(" ")
    assert_equal [255], rows.call("long " * 40).unpack("x3C" * (160 * 48)).uniq
  ensure
    session&.close
  end

  def test_highlight_follows_the_recording_scale
    result = @session.record(fps: 10, scale: 2) do |recording|
      recording.highlight(Zaniah::Bounds.new(20, 10, 20, 20), padding: 0, duration: 5)
      recording.frame
    end
    assert_equal [255, 192, 0, 255], result.frames.last.rgba.byteslice((20 * 160 + 40) * 4, 4).bytes
  end

  def test_zoom_near_an_edge_stays_inside_the_window
    result = @session.record(fps: 10) do |recording|
      recording.zoom(Zaniah::Bounds.new(0, 0, 4, 4), scale: 2, duration: 0.2)
    end
    assert_equal [255], result.frames.first.rgba.unpack("x3C" * (80 * 40)).uniq
  end

  def test_max_frames_is_enforced
    assert_raises(Syrma::Error) do
      @session.record(max_frames: 1) { |recording| recording.frame(count: 2) }
    end
  end

  def test_static_frames_share_one_buffer_and_accumulate_delay
    result = @session.record(fps: 10) { |recording| recording.frame(count: 3) }

    assert_equal 1, result.frames.length
    assert_equal 300, result.frames.first.delay_ms
  end

  def test_zoom_is_visible_while_its_duration_is_active
    plain = Syrma::Session.new(width: 80, height: 40, text: :none) { |window| CounterApp.mount(window) }
    zoomed = Syrma::Session.new(width: 80, height: 40, text: :none) { |window| CounterApp.mount(window) }
    plain_result = plain.record(fps: 10) { |recording| recording.frame }
    zoomed_result = zoomed.record(fps: 10) do |recording|
      recording.zoom(Zaniah::Bounds.new(40, 20, 20, 20), scale: 2, duration: 0.2)
    end

    refute_equal plain_result.frames.map(&:rgba), zoomed_result.frames.map(&:rgba)
  ensure
    plain&.close
    zoomed&.close
  end

  def test_chrome_does_not_change_the_application_tree
    before = @session.tree
    @session.record(fps: 10, seed: 42, chrome: {cursor: true, keycaps: true}) do |recording|
      recording.caption("demo")
      recording.frame
    end

    assert_equal before, @session.tree
  end

  private

  def run_script
    @session.record(fps: 10, seed: 42) do |recording|
      recording.frame
      recording.type_humanly("hello", cps: 12)
      recording.pause(0.2)
    end
  end
end
