# frozen_string_literal: true

require "rspec/expectations"
require_relative "../syrma"

module Syrma
  module RSpec
    module Helpers
      def zaniah_session(**options, &mount)
        (@zaniah_sessions ||= []) << Session.new(**options, &mount)
        @zaniah_sessions.last
      end

      def ui = @zaniah_sessions&.last || raise(Error, "call zaniah_session first")
      def zaniah_sessions = @zaniah_sessions || []
    end

    class << self
      def eventually(session, timeout: session.timeout)
        session.wait_for(timeout: timeout) { yield }
        true
      rescue WaitTimeout
        false
      end

      def snapshot_path(name, extension)
        example = ::RSpec.current_example
        Snapshots::Store.new.path(test_file: example.file_path, test_class: example.example_group.description,
                                  name: name, ext: extension)
      end

      def text_snapshot(name, extension, actual)
        store = Snapshots::Store.new
        path = snapshot_path(name, extension)
        if !File.exist?(path) || store.update?
          raise SnapshotMissing, "Snapshot not found: #{path}" if !File.exist?(path) && store.ci? && !store.update?

          store.write(path, actual)
          return true
        end
        golden = File.read(path, encoding: "UTF-8")
        golden == actual || raise(SnapshotMismatch, "Snapshot mismatch: #{path}#{::RSpec::Expectations.differ.diff(actual, golden)}")
      end
    end

    ::RSpec::Matchers.define :have_ui_text do |expected|
      match do |session|
        RSpec.eventually(session) { session.texts.any? { |text| expected.is_a?(Regexp) ? expected.match?(text) : text == expected } }
      end
      match_when_negated do |session|
        RSpec.eventually(session) { session.texts.none? { |text| expected.is_a?(Regexp) ? expected.match?(text) : text == expected } }
      end
      failure_message { |session| "Expected text #{expected.inspect} to appear (current: #{session.texts.inspect})" }
      failure_message_when_negated { "Expected text #{expected.inspect} to disappear" }
    end

    ::RSpec::Matchers.define :have_element do |count: nil, **criteria|
      found = ->(session) { count ? session.find(**criteria).count == count : session.find(**criteria).exists? }
      match { |session| RSpec.eventually(session) { found.call(session) } }
      match_when_negated { |session| RSpec.eventually(session) { !found.call(session) } }
      failure_message do |session|
        locator = "find(#{Criteria.new(criteria)})"
        count ? "Expected #{count} matches for #{locator} (current: #{session.find(**criteria).count})" : "Element not found: #{locator}"
      end
      failure_message_when_negated do
        "Expected #{count ? "other than #{count} matches for " : ''}find(#{Criteria.new(criteria)})#{' to disappear' unless count}"
      end
    end

    ::RSpec::Matchers.define :be_visible do
      match { |locator| RSpec.eventually(locator.driver.session) { locator.visible? } }
      match_when_negated { |locator| RSpec.eventually(locator.driver.session) { !locator.visible? } }
      failure_message { |locator| "#{locator} is not visible" }
      failure_message_when_negated { |locator| "Expected #{locator} to be hidden" }
    end

    ::RSpec::Matchers.define :be_focused do
      match { |locator| RSpec.eventually(locator.driver.session) { locator.focused? } }
      match_when_negated { |locator| RSpec.eventually(locator.driver.session) { !locator.focused? } }
      failure_message { |locator| "Expected #{locator} to be focused (current: #{UIAssertions.focus(locator.driver)})" }
      failure_message_when_negated { |locator| "Expected #{locator} not to be focused" }
    end

    ::RSpec::Matchers.define :be_clickable do
      define_method(:clickable?) do |locator|
        node = locator.resolve
        locator.driver.__send__(:check_actionable, locator.driver.tree, node, :mouse_down, :left)
      rescue ElementNotFound, NotActionable => error
        @reason = error.message
        false
      end
      match { |locator| RSpec.eventually(locator.driver.session) { clickable?(locator) } }
      match_when_negated { |locator| RSpec.eventually(locator.driver.session) { !clickable?(locator) } }
      failure_message { |locator| "#{locator} is not clickable: #{@reason}" }
      failure_message_when_negated { |locator| "Expected #{locator} not to be clickable" }
    end

    ::RSpec::Matchers.define :have_value do |expected|
      found = ->(locator) { locator.resolve_all.any? { |node| Criteria.value_match?(node.value, expected) } }
      match { |locator| RSpec.eventually(locator.driver.session) { found.call(locator) } }
      match_when_negated { |locator| RSpec.eventually(locator.driver.session) { !found.call(locator) } }
      failure_message { |locator| "Expected #{locator} value to be #{expected.inspect} (current: #{locator.resolve_all.map(&:value).inspect})" }
      failure_message_when_negated { |locator| "Expected #{locator} value not to be #{expected.inspect}" }
    end

    ::RSpec::Matchers.define :have_bg do |color|
      found = ->(locator) { locator.resolve_all.any? { |node| Criteria.new(bg: color).match?(node) } }
      match { |locator| RSpec.eventually(locator.driver.session) { found.call(locator) } }
      match_when_negated { |locator| RSpec.eventually(locator.driver.session) { !found.call(locator) } }
      failure_message { |locator| "Expected #{locator} background to be #{color.inspect}" }
      failure_message_when_negated { |locator| "Expected #{locator} background not to be #{color.inspect}" }
    end

    ::RSpec::Matchers.define :have_pixel do |x, y, color, threshold: 2|
      found = lambda do |session|
        expected = Zaniah::Color.parse(color).to_a.map { |channel| (channel * 255).round }
        session.pixel(x, y).zip(expected).all? { |left, right| (left - right).abs <= threshold }
      end
      match { |session| RSpec.eventually(session) { found.call(session) } }
      match_when_negated { |session| RSpec.eventually(session) { !found.call(session) } }
      failure_message { |session| "Expected pixel (#{x}, #{y}) to be #{color.inspect} (current: #{session.pixel(x, y).inspect})" }
      failure_message_when_negated { "Expected pixel (#{x}, #{y}) not to be #{color.inspect}" }
    end

    ::RSpec::Matchers.define :have_tooltip do |text|
      found = ->(session) { text.is_a?(Regexp) ? text.match?(session.tooltip.to_s) : session.tooltip == text }
      match { |session| RSpec.eventually(session) { found.call(session) } }
      match_when_negated { |session| RSpec.eventually(session) { !found.call(session) } }
      failure_message { |session| "Expected tooltip #{text.inspect} (current: #{session.tooltip.inspect})" }
      failure_message_when_negated { "Expected tooltip #{text.inspect} to disappear" }
    end

    ::RSpec::Matchers.define :have_menu_items do |labels|
      match { |session| RSpec.eventually(session) { session.menu.items == labels } }
      match_when_negated { |session| RSpec.eventually(session) { session.menu.items != labels } }
      failure_message { |session| "Expected menu items #{labels.inspect} (current: #{session.menu.items.inspect})" }
      failure_message_when_negated { "Expected menu items other than #{labels.inspect}" }
    end

    {
      have_panel_visible: ->(id) { [UIAssertions.panel_id(id), UIAssertions::ANY_TEXT, "panel #{id.inspect} to be visible", "#{UIAssertions::PREFIX}:panel:"] },
      have_panel_badge: ->(id, value) { [UIAssertions.panel_id(id, badge: true), value, "panel #{id.inspect} badge to be #{value.inspect}", "#{UIAssertions::PREFIX}:panel:"] },
      have_inline_overlay: ->(line:, text:) { [UIAssertions.decoration_id(:inline, line), text, "inline overlay on line #{line} with text #{text.inspect}", "#{UIAssertions::PREFIX}:decoration:inline:"] },
      have_gutter_marker: ->(line:, kind:) { [UIAssertions.decoration_id(:gutter, line, kind), UIAssertions::ANY_TEXT, "#{kind.inspect} gutter marker on line #{line}", "#{UIAssertions::PREFIX}:decoration:gutter:"] },
      have_line_highlight: ->(line:, kind:) { [UIAssertions.decoration_id(:line, line, kind), UIAssertions::ANY_TEXT, "#{kind.inspect} line highlight on line #{line}", "#{UIAssertions::PREFIX}:decoration:line:"] }
    }.each do |name, query|
      ::RSpec::Matchers.define name do |*args, **keywords|
        match do |session|
          @test_id, @text, @expectation, @prefix = query.call(*args, **keywords)
          @session = session
          RSpec.eventually(session) { UIAssertions.visible?(session, @test_id, text: @text) }
        end
        match_when_negated do |session|
          @test_id, @text, @expectation, @prefix = query.call(*args, **keywords)
          @session = session
          RSpec.eventually(session) { !UIAssertions.visible?(session, @test_id, text: @text) }
        end
        failure_message do
          "Expected #{@expectation}; observed #{UIAssertions.describe(@session, @prefix)}"
        end
        failure_message_when_negated do
          "Expected #{@expectation} not to match; observed #{UIAssertions.describe(@session, @prefix)}"
        end
      end
    end

    ::RSpec::Matchers.define :match_screenshot do |name, **options|
      match do |session|
        store = Snapshots::Store.new
        path = RSpec.snapshot_path(name, "png")
        example = ::RSpec.current_example
        Visual.check_screenshot(session, store: store, path: path,
                                artifacts: Diagnostics.dir_for("RSpec", "#{example.full_description}-0"), **options)
        true
      rescue SnapshotMismatch, SnapshotMissing => error
        @reason = error.message
        false
      end
      failure_message { @reason }
    end

    ::RSpec::Matchers.define :match_tree_snapshot do |name, root: nil, attributes: TreeFormat::DEFAULT|
      match do |session|
        node = root ? (root.is_a?(Locator) ? root.resolve : root) : session.tree.root
        RSpec.text_snapshot(name, "tree.txt", TreeFormat.dump(node, attributes: attributes))
      rescue SnapshotMismatch, SnapshotMissing => error
        @reason = error.message
        false
      end
      failure_message { @reason }
    end

    ::RSpec::Matchers.define :match_terminal_snapshot do |name, colors: false|
      match do |session|
        RSpec.text_snapshot(name, "term.txt", session.terminal_lines(colors: colors).join("\n") + "\n")
      rescue SnapshotMismatch, SnapshotMissing => error
        @reason = error.message
        false
      end
      failure_message { @reason }
    end
  end
end

::RSpec.configure do |config|
  config.include Syrma::RSpec::Helpers, type: :zaniah
  config.after(type: :zaniah) do |example|
    zaniah_sessions.each_with_index do |session, index|
      next unless example.exception

      Syrma::Diagnostics.write(session, Syrma::Diagnostics.dir_for("RSpec", "#{example.full_description}-#{index}"),
                               message: example.exception.message)
    end
    zaniah_sessions.each(&:close)
  end
end
