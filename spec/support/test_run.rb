# frozen_string_literal: true

# This standalone support script intentionally reports progress to stdout.
# rubocop:disable RSpec/Output
require 'bundler/setup'
$LOAD_PATH.unshift(File.expand_path('../../lib', __dir__))
require 'weekly_local_events'

app = WeeklyLocalEvents::Application.new
result = app.run
puts "Result: #{result}"
puts "Result.to_h: #{result.to_h}"
puts "Result.total: #{result.total}"
puts "Result.sources: #{result.sources}"
# rubocop:enable RSpec/Output
