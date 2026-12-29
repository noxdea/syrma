# frozen_string_literal: true

require_relative "test_helper"

class AssertionsTest < Minitest::Test
  include Syrma::Minitest

  def setup
    zaniah_session(width: 320, height: 240, text: :none, timeout: 0.01) { |window| CounterApp.mount(window) }
  end

  def test_visibility_clickability_and_background
    assert_visible(test_id: "inc")
    assert_hidden(test_id: "missing")
    assert_clickable(test_id: "inc")
    assert_bg ui.test_id("inc"), "#345"
    assert_raises(Minitest::Assertion) { assert_bg ui.test_id("inc"), "#fff" }
  end

  def test_pixel_and_menu_failures_are_assertions
    node = ui.test_id("inc").resolve
    x = (node.bounds.x + 5).to_i
    y = (node.bounds.y + 14).to_i
    assert_pixel x, y, "#345"
    assert_raises(Minitest::Assertion) { assert_pixel x, y, "#fff" }
    assert_raises(Minitest::Assertion) { assert_menu_items ["missing"] }
  end

  # Each assertion with an argument that holds, one that does not, and what the failure says.
  def test_every_assertion_passes_and_fails_for_the_right_reason
    root = Zaniah::Div.new.w_full.h_full.flex_col
      .child(Zaniah::Div.new.w(60).h(20).bg("#112233").test_id("on").tooltip("Tip").focusable.on_click {}.child(Zaniah::Text.new("Go")))
      .child(Zaniah::Div.new.w(60).h(0).test_id("off"))
      .child(Zaniah::Div.new.w(60).h(20).test_id("plain"))
      .child(Zaniah::Text.new("Go on"))
    zaniah_session(width: 100, height: 90, text: :none, timeout: 0.01) { |window| window.draw { root } }
    ui.press("tab")
    ui.test_id("on").hover
    ui.advance(1)
    {
      assert_ui_text: [[["Go"], ["go"], /Expected text "go" to appear \(current: .*"Go on"/], [[/ON/i], [/none/], /none/]],
      refute_ui_text: [[["go"], ["Go"], /Expected text "Go" to disappear/], [[/none/], [/^Go/], /disappear/]],
      assert_element: [[[ui.test_id("on")], [ui.test_id("none")], /Could not find find\(test_id: "none"\)/]],
      refute_element: [[[ui.test_id("none")], [ui.test_id("on")], /Expected find\(test_id: "on"\) to disappear/]],
      assert_visible: [[[ui.test_id("on")], [ui.test_id("off")], /to be visible/]],
      assert_hidden: [[[ui.test_id("off")], [ui.test_id("on")], /to be hidden/]],
      assert_clickable: [[[ui.test_id("on")], [ui.test_id("off")], /find\(test_id: "off"\) is not clickable: .*zero size/], [[ui.test_id("on")], [ui.test_id("none")], /Element not found/]],
      assert_focused: [[[ui.test_id("on")], [ui.test_id("off")], /to be focused \(current: #<div @on/]],
      assert_value: [[[ui.test_id("on"), nil], [ui.test_id("on"), "x"], /value to be "x" \(current: \[nil\]\)/]],
      assert_bg: [[[ui.test_id("on"), "#123"], [ui.test_id("on"), "#124"], /background to be "#124"/], [[{test_id: "on"}, "#112233"], [{test_id: "none"}, "#123"], /background/]],
      assert_pixel: [[[50, 2, "#112233"], [50, 2, "#112234", {threshold: 0}], /Expected pixel \(50, 2\) to be "#112234" \(current: \[17, 34, 51, 255\]\)/],
        [[50, 2, "#112235"], [50, 2, "#112236"], /current/], [[50, 2, "#142233", {threshold: 3}], [50, 2, "#152233", {threshold: 3}], /current/]],
      assert_tooltip: [[["Tip"], ["tip"], /Expected tooltip "tip" \(current: "Tip"\)/], [[/^T/], [/^t/], /tooltip/]]
    }.each do |name, cases|
      cases.each do |good, bad, message|
        call = ->((*arguments, last)) { last.is_a?(Hash) && !arguments.empty? ? __send__(name, *arguments, **last) : __send__(name, *arguments, last) }
        call.(good)
        error = assert_raises(Minitest::Assertion, "#{name} #{bad.inspect}") { call.(bad) }
        assert_match message, error.message, name
      end
    end
    %i[assert_element assert_visible assert_clickable assert_focused].each do |name|
      __send__(name, test_id: "on")
      assert_raises(Minitest::Assertion) { __send__(name, test_id: "none") }
    end
    refute_element(test_id: "none")
    assert_hidden(test_id: "off")
    assert_element(count: 2, text: /Go/)
    assert_match(/Expected 1 matches for find\(text: \/Go\/\) \(current: 2\)/, assert_raises(Minitest::Assertion) { assert_element(count: 1, text: /Go/) }.message)
    ui.mouse_move([90, 80])
    assert_raises(Minitest::Assertion) { assert_tooltip(/x/) }
  end

  def test_assertions_use_the_given_session
    other = zaniah_session(width: 50, height: 50, text: :none, timeout: 0.01) { |window| window.draw { Zaniah::Text.new("other") } }
    first = @zaniah_sessions.first
    assert_same other, ui
    assert_ui_text "Count: 0", session: first
    refute_ui_text "Count: 0"
    @zaniah_sessions, sessions = nil, @zaniah_sessions
    assert_match(/zaniah_session/, assert_raises(Syrma::Error) { ui }.message)
  ensure
    @zaniah_sessions = sessions
  end

  def test_menus_are_read_and_used
    assert_equal [false, [], nil], [ui.menu.open?, ui.menu.items, ui.menu.selected]
    ui.test_id("inc").click
    ui.test_id("inc").right_click
    assert_menu_items %w[Reset Disabled]
    ui.press("down")
    assert_equal [true, "Reset"], [ui.menu.open?, ui.menu.selected]
    assert_match(/Menu item not found: "Other"/, assert_raises(Syrma::Error) { ui.menu.select("Other") }.message)
    assert_equal :disabled, assert_raises(Syrma::NotActionable) { ui.menu.select("Disabled") }.reason
    ui.menu.select("Reset", via: :mouse)
    refute ui.menu.open?
    assert_ui_text "Count: 0"
  end

  def test_overlapping_text_is_named
    session = zaniah_session(backend: :tui, width: 160, height: 60, timeout: 0.01) do |window|
      window.draw { Zaniah::Div.new.child(Zaniah::Div.new.h(0).child(Zaniah::Text.new("under"))).child(Zaniah::Text.new("over")) }
    end
    runs = [[0, 0, "under", nil], [8, 0, "over", nil]]
    session.driver.define_singleton_method(:tree) { Struct.new(:text_runs).new(runs) }
    error = assert_raises(Minitest::Assertion) { assert_no_text_overlap }
    assert_match(%r{Terminal text overlaps: "under" / "over" \(row 0\)}, error.message)
    runs.pop
    assert_no_text_overlap(session: session)
  end

  def test_focus_is_selectable_and_asserted
    # Zaniah keeps focus on the element instance, so these outlive a frame.
    root = Zaniah::Div.new.flex_col
      .child(Zaniah::Div.new.w(20).h(20).test_id("a").focusable)
      .child(Zaniah::Div.new.w(20).h(20).test_id("b").focusable)
    session = zaniah_session(width: 100, height: 60, text: :none, timeout: 0.01) { |window| window.draw { root } }
    refute session.find(focused: true).exists?
    session.press("tab")
    assert_focused(test_id: "a", session: session)
    session.press("tab")
    assert_equal "b", session.find(focused: true).resolve.test_id
    error = assert_raises(Minitest::Assertion) { assert_focused session.test_id("a"), session: session }
    assert_match(/current: #<div @b/, error.message)
  end

  def test_nested_scopes_do_not_repeat_shared_descendants
    session = zaniah_session(width: 100, height: 60, text: :none, timeout: 0.01) do |window|
      window.draw { Zaniah::Div.new.child(Zaniah::Div.new.child(Zaniah::Div.new.w(20).h(20).test_id("c").on_click {})) }
    end
    nested = session.find(type: :div).find(test_id: "c")
    assert_equal 1, nested.count
    nested.click
  end

  def test_panel_and_decoration_assertions_use_rendered_instrumentation
    session = zaniah_session(width: 320, height: 240, text: :none, timeout: 0.01) do |window|
      InstrumentedUIApp.mount(window)
    end

    assert_panel_visible :problems, session: session
    assert_panel_badge :problems, 3, session: session
    assert_inline_overlay line: 10, text: ": String", session: session
    assert_inline_overlay line: 10, text: /String/, session: session
    assert_gutter_marker line: 0, kind: "breakpoint", session: session
    assert_gutter_marker line: 5, kind: :breakpoint, session: session
    assert_line_highlight line: 12, kind: :debug_position, session: session
  end

  def test_new_assertion_failures_report_available_instrumentation
    session = zaniah_session(width: 320, height: 240, text: :none, timeout: 0.001) do |window|
      InstrumentedUIApp.mount(window)
    end

    error = assert_raises(Minitest::Assertion) { assert_panel_badge :problems, 4, session: session }
    assert_match(/syrma:panel:problems:badge="3" \(visible\)/, error.message)
    error = assert_raises(Minitest::Assertion) do
      assert_gutter_marker line: 6, kind: :breakpoint, session: session
    end
    assert_match(/syrma:decoration:gutter:5:breakpoint/, error.message)
    assert_raises(ArgumentError) { assert_inline_overlay line: -1, text: "invalid", session: session }
    assert_raises(ArgumentError) { assert_panel_visible "problems:badge", session: session }
    assert_raises(ArgumentError) { assert_gutter_marker line: 5, kind: "breakpoint:other", session: session }
    assert_raises(ArgumentError) { assert_gutter_marker line: 5, kind: false, session: session }
    assert_raises(Minitest::Assertion) { assert_inline_overlay line: 10, text: "String", session: session }
    assert_raises(Minitest::Assertion) { assert_gutter_marker line: 9, kind: :breakpoint, session: session }
  end

  def test_assertions_resolve_the_latest_rendered_frame
    visible = false
    window = nil
    session = zaniah_session(width: 100, height: 60, text: :none, timeout: 0.001) do |current|
      window = current
      current.draw do
        visible ? Zaniah::Div.new.w(20).h(20).test_id("syrma:panel:live") : Zaniah::Div.new
      end
    end
    visible = true
    window.request_frame

    assert_panel_visible :live, session: session
  end
end
