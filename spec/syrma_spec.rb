# frozen_string_literal: true

require "syrma/rspec"
require "tmpdir"
require_relative "../test/fixtures/apps/counter_app"
require_relative "../test/fixtures/apps/instrumented_ui_app"

RSpec.describe "Syrma counter matchers", type: :zaniah do
  around do |example|
    old = ENV["SYRMA_SNAPSHOT_DIR"]
    Dir.mktmpdir("syrma-rspec") do |dir|
      ENV["SYRMA_SNAPSHOT_DIR"] = dir
      example.run
    end
  ensure
    old ? ENV["SYRMA_SNAPSHOT_DIR"] = old : ENV.delete("SYRMA_SNAPSHOT_DIR")
  end

  before { zaniah_session(width: 320, height: 240) { |window| CounterApp.mount(window) } }

  it "matches text, elements, visibility, actionability, color, and pixels" do
    ui.test_id("inc").click
    expect(ui).to have_ui_text("Count: 1")
    expect(ui).not_to have_ui_text("Count: 0")
    expect(ui).to have_element(test_id: "label")
    expect(ui.test_id("inc")).to be_visible
    expect(ui.test_id("inc")).to be_clickable
    expect(ui.test_id("inc")).to have_bg("#345")
    node = ui.test_id("inc").resolve
    expect(ui).to have_pixel((node.bounds.x + 5).to_i, (node.bounds.y + 14).to_i, "#345")
  end

  it "matches popups and snapshots" do
    ui.test_id("inc").hover
    ui.advance(0.6)
    expect(ui).to have_tooltip("Increment")
    ui.test_id("inc").right_click
    expect(ui).to have_menu_items(["Reset", "Disabled"])
    ui.menu.dismiss
    expect(ui).to match_tree_snapshot("counter")
    expect(ui).to match_screenshot("counter")
  end

  it "checks component values" do
    require "zaniah/ui"
    field = Zaniah::UI::TextField.new("old", label: "Name")
    ui = zaniah_session(width: 200, height: 80) { |window| window.draw { field } }
    name = ui.find(label: "Name")
    expect(name).to have_value("old")
    name.fill("new")
    expect(name).to have_value(/\Anew/)
    expect(name).not_to have_value("old")
  end

  it "waits for negated conditions and accepts counts and patterns" do
    inc = ui.test_id("inc")
    expect(ui).to have_element(clickable: true, count: 2)
    expect(ui).not_to have_element(clickable: true, count: 3)
    inc.hover
    ui.advance(0.6)
    expect(ui).to have_tooltip(/Incr/)
    ui.mouse_move([300, 230])
    expect(ui).not_to have_tooltip("Increment")
    expect(inc).not_to be_focused
    expect(inc).not_to have_bg("#fff")
    expect(ui.test_id("missing")).not_to be_visible

    checks = 0
    allow_hidden = Object.new
    allow_hidden.define_singleton_method(:driver) { inc.driver }
    allow_hidden.define_singleton_method(:visible?) { (checks += 1) < 3 }
    expect(allow_hidden).not_to be_visible
  end

  it "shows the difference between text snapshots" do
    expect(ui).to match_tree_snapshot("diff")
    ui.test_id("inc").click
    expect { expect(ui).to match_tree_snapshot("diff") }
      .to raise_error(RSpec::Expectations::ExpectationNotMetError, /-.*Count: 0.*\+.*Count: 1/m)
  end

  it "reports why an obscured element is not clickable" do
    second = zaniah_session(width: 320, height: 240, timeout: 0.03) { |window| CounterApp.mount(window, overlay: true) }
    expect { expect(second.test_id("inc")).to be_clickable }
      .to raise_error(RSpec::Expectations::ExpectationNotMetError, /is covered by .*overlay/)
  end
end

RSpec.describe "Syrma UI instrumentation matchers", type: :zaniah do
  before do
    zaniah_session(width: 320, height: 240, text: :none, timeout: 0.01) do |window|
      InstrumentedUIApp.mount(window)
    end
  end

  it "matches panels and decorations" do
    expect(ui).to have_panel_visible(:problems)
    expect(ui).to have_panel_badge(:problems, 3)
    expect(ui).to have_inline_overlay(line: 10, text: ": String")
    expect(ui).to have_inline_overlay(line: 10, text: /String/)
    expect(ui).to have_gutter_marker(line: 0, kind: "breakpoint")
    expect(ui).to have_gutter_marker(line: 5, kind: :breakpoint)
    expect(ui).to have_line_highlight(line: 12, kind: :debug_position)
    expect(ui).not_to have_gutter_marker(line: 9, kind: :breakpoint)
  end

  it "reports available instrumentation on mismatch" do
    expect { expect(ui).to have_line_highlight(line: 13, kind: :debug_position) }
      .to raise_error(RSpec::Expectations::ExpectationNotMetError, /syrma:decoration:line:12:debug_position/)
    expect { expect(ui).not_to have_panel_visible(:problems) }
      .to raise_error(RSpec::Expectations::ExpectationNotMetError, /not to match.*syrma:panel:problems/)
  end

  it "waits for instrumentation to disappear" do
    visible = true
    window = nil
    session = zaniah_session(width: 100, height: 60, text: :none, timeout: 0.2) do |current|
      window = current
      current.draw do
        visible ? Zaniah::Div.new.w(20).h(20).test_id("syrma:panel:temporary") : Zaniah::Div.new
      end
    end
    update = Thread.new do
      sleep 0.02
      visible = false
      window.request_frame
    end

    begin
      expect(session).not_to have_panel_visible(:temporary)
    ensure
      update.join
    end
  end
end

RSpec.describe "Syrma terminal matcher", type: :zaniah do
  around do |example|
    old = ENV["SYRMA_SNAPSHOT_DIR"]
    Dir.mktmpdir("syrma-rspec-terminal") do |dir|
      ENV["SYRMA_SNAPSHOT_DIR"] = dir
      example.run
    end
  ensure
    old ? ENV["SYRMA_SNAPSHOT_DIR"] = old : ENV.delete("SYRMA_SNAPSHOT_DIR")
  end

  it "matches terminal snapshots" do
    zaniah_session(backend: :tui, width: 160, height: 60) { |window| window.draw { Zaniah::Text.new("Terminal") } }
    expect(ui).to match_terminal_snapshot("terminal")
  end
end
