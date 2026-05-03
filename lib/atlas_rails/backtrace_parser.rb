module AtlasRails
  class BacktraceParser
    def self.parse(backtrace)
      Array(backtrace).map { |line| parse_line(line) }
    end

    def self.parse_line(line)
      raw = line.to_s
      match = raw.match(/\A(?<file>.*?):(?<line>\d+)(?::in (?<function>.+))?\z/)

      return { "raw" => raw } unless match

      frame = {
        "fileName" => match[:file],
        "lineNumber" => match[:line].to_i,
        "raw" => raw
      }
      function = clean_function_name(match[:function])
      frame["functionName"] = function if function
      frame
    end

    def self.clean_function_name(function)
      return nil unless function && !function.empty?

      function.delete_prefix("`").delete_prefix("'").delete_suffix("'")
    end
  end
end
