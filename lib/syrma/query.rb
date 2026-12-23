# frozen_string_literal: true

module Syrma
  class Criteria
    KEYS = %i[test_id key text has_text type clickable handler tooltip visible focused bg role label value states].freeze

    def initialize(conditions, predicate = nil)
      unknown = conditions.keys - KEYS
      raise ArgumentError, "Unknown search criteria: #{unknown.join(', ')}" unless unknown.empty?

      @conditions = conditions.freeze
      @predicate = predicate
    end

    def match?(node)
      @conditions.all? { |name, expected| __send__(:"match_#{name}", node, expected) } &&
        (@predicate.nil? || @predicate.call(node))
    end

    def self.value_match?(actual, expected) = expected.is_a?(Regexp) ? expected.match?(actual.to_s) : actual == expected

    def to_s = @conditions.map { |key, value| "#{key}: #{value.inspect}" }.join(", ") + (@predicate ? " + block" : "")

    private

    def text_match(actual, expected)
      return false if actual.nil?

      expected.is_a?(Regexp) ? expected.match?(actual) : actual == expected
    end

    def match_test_id(node, value) = node.test_id == value.to_s
    def match_key(node, value) = node.key == value
    def match_text(node, value) = text_match(node.text, value)
    def match_has_text(node, value) = value.is_a?(Regexp) ? value.match?(node.content_text) : node.content_text.include?(value)
    def match_type(node, value) = value.is_a?(Class) ? node.element.is_a?(value) : node.type == value
    def match_clickable(node, value) = node.clickable? == value
    def match_handler(node, value) = node.events.include?(value)
    def match_tooltip(node, value) = text_match(node.tooltip, value)
    def match_visible(node, value) = node.visible? == value
    def match_focused(node, value) = node.focused? == value
    def match_role(node, value) = node.accessibility&.role == value

    # A label names a control. The text that shows it is found with +text+.
    def match_label(node, value)
      semantic = node.accessibility
      semantic && (semantic.role != :text || @conditions[:role] == :text) && text_match(semantic.label, value)
    end

    def match_value(node, expected) = Criteria.value_match?(node.value, expected)

    def match_states(node, expected)
      states = node.accessibility&.states or return false
      expected.all? { |name, value| states.key?(name) && states[name] == value }
    end

    def match_bg(node, value) = !node.background.nil? && Zaniah::Color.parse(node.background).to_a == Zaniah::Color.parse(value).to_a
  end

  class Locator
    attr_reader :driver, :criteria, :scope, :index

    def initialize(driver, criteria, scope: nil, index: nil)
      @driver = driver
      @criteria = criteria
      @scope = scope
      @index = index
    end

    def find(**conditions, &predicate) = Locator.new(driver, Criteria.new(conditions, predicate), scope: self)
    def nth(index) = Locator.new(driver, criteria, scope: scope, index: index)
    def first = nth(0)
    def last = nth(-1)

    def candidates(tree = driver.tree)
      # Nested scope matches share descendants.
      pool = scope ? scope.resolve_all(tree).flat_map(&:descendants).uniq(&:path) : tree.nodes
      pool.select { |node| criteria.match?(node) }
    end

    def resolve_all(tree = driver.tree)
      found = candidates(tree)
      index.nil? ? found : [found[index]].compact
    end

    def resolve(tree = driver.tree, strict: driver.strict)
      found = resolve_all(tree)
      raise ElementNotFound.new(self, tree) if found.empty?
      raise AmbiguousMatch.new(self, found) if strict && found.length > 1

      found.first
    end

    def count = resolve_all.length
    def exists? = count.positive?
    def visible? = resolve_all.any?(&:visible?)
    def focused? = resolve_all.any?(&:focused?)
    def text = resolve.content_text
    def value = resolve.value
    def states = resolve.accessibility&.states || {}
    def click(**options) = driver.click(self, **options)
    def double_click(**options) = driver.double_click(self, **options)
    def hover = driver.hover(self)
    def right_click(**options) = driver.right_click(self, **options)
    def drag_to(target, **options) = driver.drag(self, target, **options)
    def fill(text) = driver.fill(self, text)
    def scroll(**options) = driver.scroll(self, **options)
    def to_s = "#{scope ? "#{scope} >> " : ''}find(#{criteria})#{index.nil? ? '' : "[#{index}]"}"
  end
end
