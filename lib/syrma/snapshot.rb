# frozen_string_literal: true

module Syrma
  Node = Data.define(:path, :element, :type, :test_id, :key, :text, :color, :font_size,
                     :bounds, :visible_bounds, :background, :border_color, :radius,
                     :handlers, :tooltip, :children, :focused, :events, :window) do
    def initialize(handlers:, events: handlers, window: nil, **attributes) = super
    def focused? = focused

    # The role, label, value, and states that the element reports to assistive technology.
    def accessibility
      return unless window && element.respond_to?(:accessibility_node)

      semantic = element.accessibility_node(Zaniah::FrameContext.new(window))
      semantic if semantic.is_a?(Zaniah::Accessibility::Node)
    end

    def value = accessibility&.value
    def editable? = element.respond_to?(:focus_handle) && !element.focus_handle&.on_input.nil?
    def visible? = visible_bounds.width.positive? && visible_bounds.height.positive?
    def clickable? = events.include?(:click) || events.include?(:mouse_down)
    def center = Zaniah::Point.new(visible_bounds.x + visible_bounds.width / 2.0,
                                   visible_bounds.y + visible_bounds.height / 2.0)
    def descendants = children.flat_map { |child| [child, *child.descendants] }
    def content_text = [text, *descendants.map(&:text)].compact.join(" ")
    def ancestor_of?(other) = other.path.length > path.length && other.path.first(path.length) == path
    def inspect = "#<#{type}#{test_id && " @#{test_id}"}#{text && " #{text.inspect}"} #{path.join('.')}>"
  end

  Tree = Data.define(:frame, :size, :root, :nodes, :hits, :text_runs, :menu, :menu_index, :tooltip, :hit_regions) do
    def hit_at(point, event: :mouse_down, button: :left)
      hits.length.times.reverse_each do |index|
        _bounds, node = hits[index]
        next unless hit_regions[index].contains?(point)

        return node if node.nil? || Tree.handles?(node, event, button)
      end
      nil
    end

    def self.handles?(node, event, button)
      case event
      when :mouse_down
        (button == :right && node.element.respond_to?(:context_menu_items) && node.element.context_menu_items) ||
          (node.events & %i[mouse_down click drag]).any?
      when :mouse_move then node.events.include?(:hover) || node.tooltip
      when :mouse_up then node.events.include?(:mouse_up)
      when :scroll then node.events.include?(:scroll_wheel)
      end
    end
  end

  class SnapshotBuilder
    def build(window)
      snapshot = Zaniah::Inspection.snapshot(window)
      by_element = {}.compare_by_identity
      nodes = []
      @window = window
      viewport = Zaniah::Bounds.new(0, 0, window.content_size.width, window.content_size.height)
      root = snapshot.root && visit(snapshot.root, viewport, [0], nodes, by_element)
      hits = snapshot.hits.map { |hit| [hit.bounds, hit.owner && by_element[hit.owner]] }
      popup = snapshot.overlays.popup
      tooltip = snapshot.overlays.tooltip
      Tree.new(frame: snapshot.frame.number, size: window.content_size, root: root,
               nodes: nodes.freeze, hits: hits.freeze, hit_regions: snapshot.hits, text_runs: snapshot.text_runs,
               menu: popup&.labels, menu_index: popup&.selected_index,
               tooltip: tooltip && tooltip[:shown] ? tooltip[:text] : nil)
    end

    private

    def visit(entry, clip, path, nodes, by_element)
      bounds = entry.bounds or return nil
      style = entry.style
      return nil if style[:display] == :none

      visible = bounds.intersect(clip)
      child_clip = style[:overflow] == :visible ? clip : visible
      index = nodes.length
      nodes << nil
      children = entry.children.each_with_index.filter_map do |child, child_index|
        visit(child, child_clip, path + [child_index], nodes, by_element)
      end
      element = entry.element
      roots = component_roots(element)
      node = Node.new(
        path: path.freeze, element: element, type: entry.type.split("::").last.downcase.to_sym,
        test_id: entry.test_id, key: entry.key,
        text: text_attr(element, :text), color: text_attr(element, :text_color),
        font_size: text_attr(element, :font_size), bounds: bounds, visible_bounds: visible,
        background: style[:background], border_color: style[:border_color],
        radius: style[:corner_radii], handlers: entry.handlers,
        tooltip: entry.tooltip, children: children.freeze, focused: entry.focused,
        events: (entry.handlers | roots.flat_map { |root| events_of(root) }).freeze, window: @window
      )
      nodes[index] = node
      [element, *roots].each { |owner| by_element[owner] = node }
      node
    end

    def events_of(root)
      events = root.respond_to?(:handlers) ? root.handlers : []
      root.respond_to?(:tooltip_text) && root.tooltip_text ? events + [:hover] : events
    end

    # A component stands for the elements it renders into, which receive its events.
    def component_roots(element)
      roots = []
      while element.respond_to?(:root) && (element = element.root) && roots.none? { |root| root.equal?(element) }
        roots << element
      end
      roots
    end

    def text_attr(element, name) = element.is_a?(Zaniah::Text) ? element.public_send(name) : nil
  end
end
