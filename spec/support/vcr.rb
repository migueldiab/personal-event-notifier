# frozen_string_literal: true

require 'fileutils'
require 'vcr'

VCR_CASSETTE_DIR = File.join(SPEC_ROOT, 'fixtures', 'vcr_cassettes')
FileUtils.mkdir_p(VCR_CASSETTE_DIR)

VCR.configure do |config|
  config.cassette_library_dir = VCR_CASSETTE_DIR
  config.hook_into :webmock
  config.default_cassette_options = {
    record: :none,
    match_requests_on: %i[method uri]
  }
  config.allow_http_connections_when_no_cassette = false
end
