# frozen_string_literal: true

require_relative "test_helper"
require "zaniah/ui"

class FormTest < Minitest::Test
  include Syrma::Minitest

  UI = Zaniah::UI

  def setup
    @changes = []
    fields = [
      UI::TextField.new("old", label: "Name").on_change { |value, _cx| @changes << value },
      UI::TextArea.new("one", label: "Notes"),
      UI::Checkbox.new("Accept", value: false),
      UI::TextField.new("fixed", label: "Locked", disabled: true),
      UI::Button.new("Save").disabled,
      UI::Button.new("Send").test_id("send").on_click { @changes << :sent }
    ]
    zaniah_session(width: 300, height: 400) { |window| window.draw { Zaniah::Div.new.children(fields) } }
  end

  def test_fill_replaces_the_value_of_a_labeled_input
    ui.find(label: "Name").fill("新しい名前")
    assert_value({role: :textbox, label: "Name"}, "新しい名前")
    assert_equal ["新しい名前"], @changes
    assert_focused label: "Name"

    ui.find(label: "Notes").fill("two\nthree")
    assert_equal "two\nthree", ui.find(label: "Notes").value
    ui.find(label: "Name").fill("")
    assert_value({label: "Name"}, "")
  end

  def test_find_by_role_label_value_and_states
    accept = ui.find(role: :checkbox, label: /acc/i)
    assert_equal false, accept.states[:checked]
    accept.click
    assert_element role: :checkbox, states: {checked: true}
    refute_element role: :checkbox, states: {checked: false}
    assert_equal "Save", ui.find(role: :button, states: {disabled: true}).text
    assert_equal 1, ui.find(role: :textbox, value: "fixed").count
    refute ui.find(states: {unknown: nil}).exists?
  end

  def test_component_receives_clicks_as_one_element
    ui.button("Send").click
    ui.test_id("send").click
    ui.text("Send").click
    assert_equal %i[sent sent sent], @changes
    assert_clickable role: :button, label: "Send"
    refute_includes Syrma::TreeFormat.dump(ui.tree.root), "on=click"
  end

  def test_reports_inputs_that_cannot_be_filled_and_wrong_values
    ui.session.instance_variable_set(:@timeout, 0.05)
    error = assert_raises(Syrma::WaitTimeout) { ui.find(label: "Locked").fill("x") }
    assert_match(/editable: find\(label: "Locked"\)/, error.message)
    assert_raises(Syrma::WaitTimeout) { ui.find(label: "Missing").fill("x") }
    error = assert_raises(Minitest::Assertion) { assert_value({label: "Name"}, "new") }
    assert_match(/current: \["old"\]/, error.message)
  end
end
