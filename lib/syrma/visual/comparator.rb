# frozen_string_literal: true

module Syrma
  class Comparator
    MAX_CACHED_COLORS = 65_536

    Result = Data.define(:width, :height, :diff_pixels, :diff_image) do
      def ratio = diff_pixels.fdiv(width * height)
    end

    def initialize(threshold: 0)
      raise ArgumentError, "threshold must be between 0 and 255" unless threshold.is_a?(Numeric) && threshold.between?(0, 255)

      @threshold = threshold
    end

    def compare(width, height, expected, actual)
      expected_size = width * height * 4
      unless expected.bytesize == actual.bytesize && expected.bytesize == expected_size
        raise ArgumentError, "Image dimensions do not match"
      end

      count = 0
      background = Hash.new do |cache, pixel|
        gray = (((pixel >> 24) * 30 + ((pixel >> 16) & 255) * 59 + ((pixel >> 8) & 255) * 11) / 300 + 170).clamp(0, 255)
        cache[pixel] = gray * 0x01010100 | 255
      end
      diff = String.new(capacity: expected_size, encoding: Encoding::BINARY)
      row_bytes = width * 4
      height.times do |y|
        background.clear if background.size > MAX_CACHED_COLORS
        before = expected.unpack("N#{width}", offset: y * row_bytes)
        image = before.map { |pixel| background[pixel] }
        if expected.byteslice(y * row_bytes, row_bytes) != actual.byteslice(y * row_bytes, row_bytes)
          after = actual.unpack("N#{width}", offset: y * row_bytes)
          width.times do |x|
            next if before[x] == after[x] || !different?(before[x], after[x])

            count += 1
            image[x] = 0xff0000ff
          end
        end
        diff << image.pack("N*")
      end
      Result.new(width: width, height: height, diff_pixels: count, diff_image: diff)
    end

    private

    def different?(left, right)
      [24, 16, 8, 0].any? { |shift| (((left >> shift) & 255) - ((right >> shift) & 255)).abs > @threshold }
    end
  end
end
