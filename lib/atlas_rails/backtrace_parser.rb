module AtlasRails
  class BacktraceParser
    def self.parse(backtrace)
      Array(backtrace).map { |line| parse_line(line) }
    end

    def self.parse_line(line)
      raw = line.to_s
      file, line_number, raw_function = parse_parts(raw)

      return { "raw" => raw } unless file && line_number

      frame = {
        "fileName" => file,
        "filename" => file,
        "lineNumber" => line_number.to_i,
        "lineno" => line_number.to_i,
        "inApp" => in_app_frame?(file),
        "in_app" => in_app_frame?(file),
        "raw" => raw
      }
      function = clean_function_name(raw_function)
      frame["functionName"] = function if function
      frame["function"] = function if function
      frame
    end

    def self.parse_parts(raw)
      frame, function = raw.split(":in ", 2)
      file, separator, line_number = frame.rpartition(":")
      return nil unless separator == ":" && integer_string?(line_number)

      [file, line_number, function]
    end

    def self.integer_string?(value)
      !value.empty? && value.each_byte.all? { |byte| byte >= 48 && byte <= 57 }
    end

    def self.clean_function_name(function)
      return nil unless function && !function.empty?

      function.delete_prefix("`").delete_prefix("'").delete_suffix("'")
    end

    def self.in_app_frame?(file)
      path = file.to_s
      return false if path.empty?

      !path.include?("/gems/") && !path.include?("/ruby/") && !path.include?("/.rbenv/")
    end
  end
end
