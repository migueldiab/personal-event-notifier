# frozen_string_literal: true

require 'spec_helper'
require 'vcr'

RSpec.describe VCR do
  it 'replays recordings during normal test runs instead of hitting real sites' do
    expect(described_class.configuration.default_cassette_options[:record]).to eq(:none)
  end

  it 'stores cassettes under the project fixture directory' do
    expect(described_class.configuration.cassette_library_dir).to eq(VCR_CASSETTE_DIR)
    expect(VCR_CASSETTE_DIR).to eq(File.expand_path('../../fixtures/vcr_cassettes', __dir__))
  end

  it 'finds the committed cassettes in that directory' do
    expect(Dir.glob(File.join(VCR_CASSETTE_DIR, '*.yml'))).not_to be_empty
  end

  it 'matches recorded requests by method and URI' do
    expect(described_class.configuration.default_cassette_options[:match_requests_on]).to include(:method, :uri)
  end

  it 'blocks real HTTP when no cassette is in use' do
    expect(described_class.configuration.allow_http_connections_when_no_cassette?).to be false
  end
end
