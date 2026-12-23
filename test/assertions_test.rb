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
