# frozen_string_literal: true

require 'simplecov'
SimpleCov.start do
  skip '/spec/'
  skip '/.bundle/'
  group 'Libraries', 'lib'
end

require 'weekly_local_events'
require 'weekly_local_events/utils/date_helper'
require 'weekly_local_events/scrapers/austin_chronicle_rss_scraper'

require 'rspec/core'
require 'rspec/expectations'
require 'rspec/mocks'
require 'factory_bot'
require 'faker'

SPEC_ROOT = File.expand_path(__dir__)
REPO_ROOT = File.expand_path('..', SPEC_ROOT)

# Path helpers shared by every split (unit/integration/contract/e2e). Specs
# resolve fixtures and cassettes through these instead of __dir__-relative
# paths, so moving a spec between splits never breaks its references.
module SpecPathHelpers
  def spec_fixture_path(*parts)
    File.join(SPEC_ROOT, 'fixtures', *parts.map(&:to_s))
  end

  def vcr_cassette_path(*parts)
    File.join(SPEC_ROOT, 'fixtures', 'vcr_cassettes', *parts.map(&:to_s))
  end
end

require_relative 'support/webmock'
require_relative 'support/vcr'

Faker::Config.locale = 'en_US'

RSpec.configure do |config|
  config.include FactoryBot::Syntax::Methods
  config.include SpecPathHelpers

  config.define_derived_metadata(file_path: %r{/spec/unit/}) { |metadata| metadata[:type] = :unit }
  config.define_derived_metadata(file_path: %r{/spec/integration/}) { |metadata| metadata[:type] = :integration }
  config.define_derived_metadata(file_path: %r{/spec/contract/}) { |metadata| metadata[:type] = :contract }
  config.define_derived_metadata(file_path: %r{/spec/e2e/}) { |metadata| metadata[:type] = :e2e }

  config.before(:suite) do
    FactoryBot.find_definitions
  end

  config.before do
    Faker::Config.locale = 'en_US'
  end

  config.expect_with :rspec do |expectations|
    expectations.include_chain_clauses_in_custom_matcher_descriptions = true
  end

  config.mock_with :rspec do |mocks|
    mocks.verify_partial_doubles = true
  end

  config.shared_context_metadata_behavior = :apply_to_host_groups
end
