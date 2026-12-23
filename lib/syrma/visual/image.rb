# frozen_string_literal: true

module Syrma
  module Visual
    module Image
      module_function

      def crop(rgba, width, height, bounds)
        x = bounds.x.floor.clamp(0, width)
        y = bounds.y.floor.clamp(0, height)
        cropped_width = bounds.right.ceil.clamp(0, width) - x
        cropped_height = bounds.bottom.ceil.clamp(0, height) - y
        raise ArgumentError, "Screenshot region is empty or outside the window" unless cropped_width.positive? && cropped_height.positive?

        out = String.new(capacity: cropped_width * cropped_height * 4, encoding: Encoding::BINARY)
        cropped_height.times do |row|
          out << rgba.byteslice(((y + row) * width + x) * 4, cropped_width * 4)
        end
        [cropped_width, cropped_height, out]
      end

      def mask!(rgba, width, height, bounds, color: [255, 0, 255, 255])
        left = bounds.x.floor.clamp(0, width)
        row_pixels = color.pack("C4") * [bounds.right.ceil.clamp(0, width) - left, 0].max
        (bounds.y.floor.clamp(0, height)...bounds.bottom.ceil.clamp(0, height)).each do |row|
          rgba[(row * width + left) * 4, row_pixels.bytesize] = row_pixels
        end
        rgba
      end
    end
  end
end
