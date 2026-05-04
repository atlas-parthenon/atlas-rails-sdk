require "test_helper"

class BacktraceParserTest < Minitest::Test
  def test_parses_ruby_backtrace_line
    frame = AtlasRails::BacktraceParser.parse_line("app/controllers/orders_controller.rb:42:in `create'")

    assert_equal "app/controllers/orders_controller.rb", frame.fetch("fileName")
    assert_equal "app/controllers/orders_controller.rb", frame.fetch("filename")
    assert_equal 42, frame.fetch("lineNumber")
    assert_equal 42, frame.fetch("lineno")
    assert_equal "create", frame.fetch("functionName")
    assert_equal "create", frame.fetch("function")
    assert_equal true, frame.fetch("inApp")
    assert_equal true, frame.fetch("in_app")
    assert_equal "app/controllers/orders_controller.rb:42:in `create'", frame.fetch("raw")
  end

  def test_parses_single_quoted_function_name
    frame = AtlasRails::BacktraceParser.parse_line("app/jobs/sync_job.rb:12:in 'perform'")

    assert_equal "perform", frame.fetch("functionName")
  end

  def test_keeps_unparsed_lines_as_raw_frames
    frame = AtlasRails::BacktraceParser.parse_line("from native")

    assert_equal({ "raw" => "from native" }, frame)
  end
end
