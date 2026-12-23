# frozen_string_literal: true

module Syrma
  module Codegen
    # Pointer travel, in pixels, that separates a drag from a click.
    DRAG_DISTANCE = 4

    module_function

    def generate(lines, framework: :minitest)
      records = lines.filter_map { |line| EventCodec.parse(line) unless line.strip.empty? }
      body = operations(records).map { |line| "    #{line}" }.join("\n")
      framework == :rspec ? rspec(body) : minitest(body)
    rescue KeyError => error
      raise ArgumentError, "Invalid recording: #{error.message}"
    end

    def operations(records)
      output = []
      text = +""
      composing = false
      flush = -> { output << "ui.type(#{text.inspect})" unless text.empty?; text.clear }
      records.each_with_index do |record, index|
        type = record["type"]
        if type == "TextInput"
          value = record.fetch("fields").fetch("text")
          composing ? output << "ui.commit(#{value.inspect})" : text << value
          composing = false
          next
        end
        next if type == "KeyUp" || typing_key?(records, index)

        composing = type == "Composition" || (composing && type.start_with?("Mouse"))
        operation = type == "MouseDown" ? pointer_operation(records, index) : operation(record)
        next unless operation

        flush.call
        output.pop if type == "MouseDown" && completes_double_click?(records, index, operation, output.last)
        output << operation
      end
      flush.call
      output << "# TODO: add assertions"
    end

    def pointer_operation(records, index)
      record = records[index]
      fields = record.fetch("fields")
      point = fields.fetch("position")
      target = locator(record["target"])
      button = fields["button"].to_s
      count = fields["click_count"].to_i
      options = []
      options << "button: #{button.to_sym.inspect}" unless ["", "left"].include?(button)
      options << "modifiers: #{fields['modifiers'].inspect}" if fields["modifiers"]&.any?
      if (finish = drag_finish(records, index, point))
        return "ui.drag(#{[target || coordinates(point), coordinates(finish), *options].join(', ')})"
      end

      method = count == 2 ? "double_click" : "click"
      if button == "right" && count < 2
        method = "right_click"
        options.shift
      end
      options << "count: #{count}" if count > 2
      return "ui.#{method}(#{[target || coordinates(point), *options].join(', ')})" if target.nil? || options.any?

      "#{target}.#{method}"
    end

    # A recorded double click is a single click followed by one with a count of two.
    def completes_double_click?(records, index, operation, previous_operation)
      return false unless operation.include?("double_click")

      previous = records.first(index).rindex { |record| record["type"] == "MouseDown" }
      !previous.nil? && previous_operation == pointer_operation(records, previous)
    end

    def drag_finish(records, index, start)
      button = records[index].dig("fields", "button")
      release = (index + 1...records.length).find do |candidate|
        records[candidate]["type"] == "MouseUp" && records[candidate].dig("fields", "button") == button
      end
      return unless release

      finish = records[release].fetch("fields").fetch("position")
      finish if Math.hypot(finish.fetch("x") - start.fetch("x"), finish.fetch("y") - start.fetch("y")) >= DRAG_DISTANCE
    end

    def coordinates(point) = "[#{point.fetch('x')}, #{point.fetch('y')}]"

    def operation(record)
      fields = record.fetch("fields")
      case record["type"]
      when "KeyDown" then "ui.press(#{fields.fetch('keystroke').inspect})"
      when "ScrollWheel"
        delta = fields.fetch("delta")
        modifiers = ", modifiers: #{fields['modifiers'].inspect}" if fields["modifiers"]&.any?
        "ui.scroll(#{coordinates(fields.fetch('position'))}, dx: #{delta.fetch('x')}, dy: #{delta.fetch('y')}#{modifiers})"
      when "Composition" then "ui.compose(#{fields.fetch('text').inspect}, selection: #{fields['selection'].inspect})"
      when "FileDrop"
        "ui.drop_files(#{fields.fetch('paths').inspect}, at: #{coordinates(fields.fetch('position'))})"
      end
    end

    def locator(target)
      return unless target

      nth = ".nth(#{target['index']})" if target["index"].is_a?(Integer)
      if target["test_id"]
        "ui.find(test_id: #{target['test_id'].inspect})#{nth}"
      elsif !target["text"].to_s.empty?
        "ui.button(#{target['text'].inspect})#{nth}"
      end
    end

    def typing_key?(records, index)
      records[index]["type"] == "KeyDown" && records[index + 1]&.fetch("type") == "TextInput"
    end

    def minitest(body)
      <<~RUBY
        require "syrma/minitest"

        class RecordedUiTest < Minitest::Test
          include Syrma::Minitest

          def setup
            zaniah_session { |window| } # TODO: mount the application, for example MyTool.mount(window)
          end

          def test_recorded_flow
        #{body}
          end
        end
      RUBY
    end

    def rspec(body)
      <<~RUBY
        require "syrma/rspec"

        RSpec.describe "recorded UI", type: :zaniah do
          before { zaniah_session { |window| } } # TODO: mount the application, for example MyTool.mount(window)

          it "replays the flow" do
        #{body}
          end
        end
      RUBY
    end
  end
end
