# frozen_string_literal: true

require_relative "test_helper"
require "tmpdir"

class DrivingTest < Minitest::Test
  Z = Zaniah
  I = Z::Input

  def teardown = @sessions&.each(&:close)

  def open(width: 200, height: 100, **options, &draw)
    session = Syrma::Session.new(width: width, height: height, **{text: :none, timeout: 0.03}.merge(options)) { |window| window.draw(&draw) if draw }
    (@sessions ||= []) << session
    session
  end

  def events(session) = session.event_log.map(&:input)

  def test_options_are_checked
    [{backend: :mac}, {event_frames: :all}, {raster: :now}, {clock: :other}, {text: :other}, {timeout: "x"}].each do |options|
      assert_raises(ArgumentError, options.inspect) { open(**options) { Z::Div.new } }
    end
    error = assert_raises(ArgumentError) { open(text: :deterministic, fonts: ["/none/a.ttf", "/none/b.ttf"]) { Z::Div.new } }
    assert_match(%r{Fonts not found: .*/none/a.ttf, .*/none/b.ttf}, error.message)
    assert_raises(Syrma::Error) { Syrma::Session.for_app(Z::App.new) { nil } }
    system = Z::TextSystem::Renderer.new
    assert_same system, open(text: system) { Z::Div.new }.window.text_system
    assert_nil open(text: :none) { Z::Div.new }.window.text_system
  end

  def test_the_first_extra_font_is_the_main_one
    font = File.expand_path(Z.bundled_font_path)
    session = open(text: :deterministic, fonts: [font]) { Z::Text.new("x") }
    assert_equal [Z.bundled_font_path, font], session.font_paths
    assert_empty open { Z::Div.new }.font_paths
  end

  def test_windows_are_chosen_by_title_or_index
    app = Z::App.new
    session = Syrma::Session.for_app(app, text: :none) do |target|
      %w[one two].each { |title| target.open_window(width: 100, height: 50, title: title) { Z::Text.new(title) } }
    end
    (@sessions ||= []) << session
    assert_equal "one", session.window.title
    assert_equal ["two"], session.window(title: "two").texts
    assert_equal ["two"], session.texts
    assert_equal ["one"], session.window(index: 0).texts
    assert_match(/title: "three"/, assert_raises(Syrma::Error) { session.window(title: "three") }.message)
    assert_match(/index: 5/, assert_raises(Syrma::Error) { session.window(index: 5) }.message)
  end

  def test_the_session_answers_for_its_driver
    session = open { Z::Text.new("x") }
    assert_respond_to session, :click
    refute_respond_to session, :unknown
    assert_raises(NoMethodError) { session.unknown }
    assert_nil session.exit_status
    assert_raises(Syrma::Error) { open(clock: :real) { Z::Div.new }.advance(1) }
    assert_raises(Syrma::Error) { open(clock: -> { 1.0 }) { Z::Div.new }.advance(1) }
  end

  def test_waiting_ends_with_the_condition_or_an_explanation
    session = open { Z::Div.new }
    count = 0
    assert_equal 3, session.wait_for { (count += 1) == 3 && count }
    error = assert_raises(Syrma::WaitTimeout) { session.wait_for("plain", timeout: 0) { nil } }
    assert_equal "Timed out after 0 seconds: plain", error.message
    assert_match(/seconds: late$/, assert_raises(Syrma::WaitTimeout) { session.wait_for(-> { "late" }) { false } }.message)
  end

  def test_pixels_and_screenshots
    session = open(width: 4, height: 3) { Z::Div.new.child(Z::Div.new.w(2).h(1).bg("#ff0000")) }
    assert_equal [255, 0, 0, 255], session.pixel(1, 0)
    refute_equal [255, 0, 0, 255], session.pixel(2, 0)
    refute_equal [255, 0, 0, 255], session.pixel(1, 1)
    assert session.pixel(3, 2)
    [[4, 0], [0, 3], [-1, 0], [0, -1]].each { |x, y| assert_raises(RangeError) { session.pixel(x, y) } }
    Dir.mktmpdir do |dir|
      path = File.join(dir, "x.png")
      assert_equal path, session.screenshot(path)
      assert_equal [4, 3, session.screenshot], Z::PNG.decode(File.binread(path))
    end
  end

  def test_terminal_methods_need_a_terminal
    session = open { Z::Div.new }
    assert_raises(Syrma::UnsupportedBackend) { session.terminal_lines }
    assert_raises(Syrma::UnsupportedBackend) { session.feed_terminal("x") }
    terminal = open(backend: :tui, width: 160, height: 40) { Z::Text.new("a b", color: "#ff8000") }
    assert_equal ["a b"], terminal.terminal_lines.map(&:strip).reject(&:empty?)
    assert_match(/\{#ff8000\}a b/, terminal.terminal_lines(colors: true).join)
  end

  def test_offsets_count_from_the_corner_of_the_target
    session = open { Z::Div.new.p(10).child(Z::Div.new.w(40).h(20).test_id("x").on_click {}) }
    [[5, 6], Z::Point.new(5, 6)].each do |offset|
      session.click({test_id: "x"}, offset: offset)
      assert_equal Z::Point.new(15, 16), events(session).grep(I::MouseDown).last.position
    end
    session.test_id("x").click(count: 3, button: :middle, modifiers: ["alt"])
    down = events(session).grep(I::MouseDown).last
    assert_equal [Z::Point.new(30, 20), :middle, ["alt"], 3], [down.position, down.button, down.modifiers, down.click_count]
    session.click(test_id: "x")
    assert_equal :left, events(session).last.button
  end

  def test_targets_that_cannot_be_clicked_are_explained
    session = open do
      Z::Div.new.w_full.h_full.flex_col
        .child(Z::Div.new.w(0).h(10).test_id("empty").on_click {})
        .child(Z::Div.new.w(10).h(10).test_id("plain"))
        .child(Z::Div.new.w(50).h(20).flex_col.overflow_hidden.child(Z::Div.new.m(30).w(20).h(40).min_h(40).test_id("clipped").on_click {}))
    end
    {"empty" => /zero size/, "plain" => /No element receives events|is covered by/, "clipped" => /outside the viewport/, "none" => /Element not found/}.each do |id, message|
      error = assert_raises(Syrma::WaitTimeout, id) { session.test_id(id).click }
      assert_match(/Target did not become actionable: find\(test_id: "#{id}"\)/, error.message)
      assert_match message, error.message, id
    end
    session.click({test_id: "plain"}, force: true)
    assert_equal Z::Point.new(5, 15), events(session).last.position
  end

  def test_drags_need_steps
    session = open { Z::Div.new.w(100).h(50).test_id("x").on_drag { |*| } }
    [0, -1, 1.5, nil].each { |steps| assert_raises(ArgumentError) { session.drag([1, 1], [5, 5], steps: steps) } }
    session.drag([0, 0], [8, 4], steps: 2, button: :right, modifiers: ["alt"])
    assert_equal [[0, 0], [4, 2], [8, 4]], events(session).grep(I::MouseMove).map { |event| [event.position.x, event.position.y] }
    assert_equal [[:right, ["alt"]]] * 2, events(session).grep_v(I::MouseMove).map { |event| [event.button, event.modifiers] }
  end

  def test_typing_sends_keys_around_the_text
    session = open { Z::Div.new }
    session.type("A b")
    assert_equal ["a", "A", "a", "space", " ", "space", "b", "b", "b"], events(session).map { |event| event.is_a?(I::TextInput) ? event.text : event.keystroke }
    quiet = open { Z::Div.new }
    quiet.type("é1", key_events: false)
    assert_equal [I::TextInput.new("é"), I::TextInput.new("1")], events(quiet)
    quiet.key_down("cmd-a", held: true)
    assert_equal I::KeyDown.new(I::Keystroke.normalize("cmd-a"), true), events(quiet).last
  end

  def test_frames_are_drawn_after_each_event_or_after_each_gesture
    frames = %i[each gesture].map do |mode|
      drawn = 0
      session = open(event_frames: mode) { drawn += 1; Z::Div.new.w(50).h(50).on_click {} }
      session.window.on_input { |_event| session.window.request_frame }
      before = drawn
      session.type("ab")
      drawn - before
    end
    assert_equal 2, frames.last
    assert_operator frames.first, :>, 2
  end

  def test_scrolling_stops_at_the_wanted_row_or_gives_up
    widgets = Syrma::Session.new(width: 300, height: 220, text: :none) { |window| WidgetsApp.mount(window) }
    @sessions = [widgets]
    list = widgets.test_id("list-wrap")
    assert widgets.scroll_until(list, found: {test_id: "row-40"}).visible?
    refute widgets.test_id("row-3").visible?
    error = assert_raises(Syrma::ElementNotFound) { widgets.scroll_until(list, found: {test_id: "row-500"}, max: 2, step: 5) }
    assert_match(/row-500/, error.message)
    assert_equal [5, 5], events(widgets).grep(I::ScrollWheel).last(2).map { |event| event.delta.y }
  end
end

class SearchTest < Minitest::Test
  Z = Zaniah

  def setup
    @session = Syrma::Session.new(width: 300, height: 200, text: :none, timeout: 0.03, strict: false) do |window|
      window.draw do
        Z::Div.new.w_full.h_full.flex_col
          .child(Z::Div.new.w(100).h(30).bg("#336699").test_id("a").key(:k).tooltip("Tip A").on_click {}.child(Z::Text.new("Save all")))
          .child(Z::Div.new.w(100).h(30).test_id("b").on_scroll_wheel { |*| }.child(Z::Text.new("Save")).child(Z::Text.new("now")))
          .child(Z::Div.new.w(100).h(0).test_id("c"))
      end
    end
  end

  def teardown = @session.close

  def ids(**criteria, &block) = @session.all(**criteria, &block).map(&:test_id).compact

  def test_each_criterion_selects_elements
    {{test_id: "a"} => %w[a], {test_id: :b} => %w[b], {key: :k} => %w[a], {tooltip: "Tip A"} => %w[a], {tooltip: /tip/i} => %w[a], {tooltip: "Tip"} => [],
      {clickable: true} => %w[a], {handler: :click} => %w[a], {handler: :scroll_wheel} => %w[b], {bg: "#369"} => %w[a], {bg: "#000"} => [],
      {visible: false} => %w[c], {visible: true, type: :div} => %w[a b], {type: Z::Div} => %w[a b c], {focused: true} => [],
      {has_text: "Save", type: :div} => %w[a b], {has_text: /now/, type: :div} => %w[b], {has_text: "none"} => [], {test_id: "a", clickable: false} => []}.each do |criteria, wanted|
      assert_equal wanted, ids(**criteria), criteria.inspect
    end
    assert_equal ["Save"], @session.all(text: "Save").map(&:text)
    assert_equal ["Save all", "Save"], @session.all(text: /^Save/).map(&:text)
    assert_equal %w[b], ids(type: :div) { |node| node.children.length == 2 }
    assert_match(/unknown/i, assert_raises(ArgumentError) { @session.find(other: 1, more: 2) }.message)
  end

  def test_locators_describe_themselves_and_pick_by_position
    inner = @session.find(test_id: "b").find(text: /now|Save/) { true }
    assert_equal 'find(test_id: "b") >> find(text: /now|Save/ + block)', inner.to_s
    assert_equal 'find(test_id: "b") >> find(text: /now|Save/ + block)[1]', inner.nth(1).to_s
    assert_equal ["Save", "now", "now", nil], [inner.first, inner.last, inner.nth(1), inner.nth(2)].map { |locator| locator.resolve_all.first&.text }
    assert_equal "Save now", @session.test_id("b").text
    assert_equal({}, @session.test_id("b").states)
    assert_nil @session.test_id("b").value
    assert_equal [true, false], [@session.test_id("a").visible?, @session.test_id("c").visible?]
    refute @session.test_id("a").focused?
  end

  def test_buttons_are_the_innermost_elements_with_the_label
    assert_equal ["a"], @session.button("Save all").resolve_all.map(&:test_id)
    assert_empty @session.button("Save").resolve_all
  end

  def test_the_element_at_a_point_depends_on_the_event
    assert_equal "a", @session.at(5, 5).test_id
    assert_equal "a", @session.at(Z::Point.new(5, 5), event: :mouse_move).test_id
    assert_nil @session.at(5, 35)
    assert_equal "b", @session.at(5, 35, event: :scroll).test_id
    assert_nil @session.at(5, 5, event: :scroll)
    assert_nil @session.at(5, 5, event: :mouse_up)
    assert_nil @session.at(250, 150)
  end
end

class FormatTest < Minitest::Test
  Z = Zaniah

  def test_terminal_frames_become_lines
    lines = ->(output, **options) { Syrma::TerminalFormat.lines(output, **options) }
    assert_equal ["new", "", "b"], lines.("old\e[Hnew  \r\n \r\n\e[1mb\e[0m")
    assert_empty lines.("")
    assert_equal ["{#0a14ff}x"], lines.("\e[H\e[38;2;10;20;255mx\e[0m", colors: true)
    assert_equal ["x"], lines.("\e[H\e[38;2;10;20;255mx\e[?25l")
  end

  def test_overlaps_are_found_by_row_and_width
    overlaps = ->(*runs) { Syrma::TerminalFormat.overlaps(runs) }
    assert_equal [["ab", "c", 0]], overlaps.([0, 0, "ab", nil], [8, 5, "c", nil])
    assert_empty overlaps.([0, 0, "ab", nil], [16, 0, "c", nil])
    assert_empty overlaps.([0, 0, "ab", nil], [0, 20, "c", nil])
    assert_equal [["c", "日本", 1]], overlaps.([24, 20, "c", nil], [0, 39, "日本", nil])
    assert_empty overlaps.([32, 20, "c", nil], [0, 39, "日本", nil])
  end

  def test_trees_show_the_chosen_attributes
    session = Syrma::Session.new(width: 100, height: 60, text: :none) do |window|
      window.draw do
        Z::Div.new.child(Z::Div.new.w(50.5).h(40).bg("#123456").test_id("a").tooltip("Tip").on_click {}
          .child(Z::Text.new("x \"y\""))
          .child(Z::Div.new.w(3).h(4).bg("#0000")))
      end
    end
    root = session.tree.root.children.first
    lines = Syrma::TreeFormat.dump(root).lines(chomp: true)
    assert_match(/\Adiv @a \[0,0 50\.5x40\] bg=#123456 on=\S*click\S* tooltip="Tip"\z/, lines[0])
    assert_match(/\A  text "x \\"y\\"" \[0,0 /, lines[1])
    assert_match(/\A  div \[[\d.,]+ 3x4\]\z/, lines[2])
    assert_equal "div\n  text\n  div\n", Syrma::TreeFormat.dump(root, attributes: [])
    assert_equal "div @a\n  text\n  div\n", Syrma::TreeFormat.dump(root, attributes: [:test_id])
  ensure
    session&.close
  end
end
