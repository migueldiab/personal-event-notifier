# frozen_string_literal: true

# require "rspec"
require 'spec_helper'
require 'tempfile'
require 'yaml'

RSpec.describe WeeklyLocalEvents::Config do
  # These examples assert both the presence and the absence of credential keys,
  # so a developer's own Telegram env vars must not leak into them.
  around do |example|
    names = %w[NOTIFICATION_CHANNEL_ID TELEGRAM_BOT_TOKEN]
    originals = names.to_h { |name| [name, ENV.delete(name)] }
    example.run
  ensure
    originals.each { |name, value| ENV[name] = value }
  end

  # Retain the Tempfile object itself; dropping it lets GC unlink the path mid-example.
  let(:config_file) { Tempfile.new(['config', '.yml']) }
  let(:config_path) { config_file.path }
  let(:yaml_content) do
    {
      'notification_channel_id' => '-1004330304115',
      'telegram_bot_token' => '123456:ABC-DEF',
      'sites' => %w[austin_chronicle do512],
      'log_level' => 'DEBUG',
      'date_range_days' => 14,
      'request_timeout' => 60,
      'request_delay' => 5,
      'max_retries' => 5
    }
  end

  before do
    File.write(config_path, yaml_content.to_yaml)
    allow(File).to receive(:expand_path).and_call_original
    allow(File).to receive(:expand_path).with('~/.hermes/weekly_local_events/config.yml')
                                        .and_return(config_path)
  end

  after do
    config_file.close!
  end

  describe '#initialize' do
    it 'loads config from YAML file' do
      config = described_class.new
      expect(config.sites).to eq(%w[austin_chronicle do512])
      expect(config.log_level).to eq('DEBUG')
      expect(config.date_range_days).to eq(14)
      expect(config.request_timeout).to eq(60)
      expect(config.request_delay).to eq(5)
      expect(config.max_retries).to eq(5)
    end

    it 'uses default values when YAML keys are missing' do
      File.write(config_path, {
        'notification_channel_id' => '-1004330304115',
        'telegram_bot_token' => '123456:ABC-DEF'
      }.to_yaml)

      config = described_class.new
      expect(config.sites).to eq(%w[austin_chronicle do512 community_impact eventbrite_austin eventbrite_api
                                    visit_cedar_park cedar_park])
      expect(config.log_level).to eq('INFO')
      expect(config.date_range_days).to eq(7)
      expect(config.request_timeout).to eq(30)
      expect(config.request_delay).to eq(2)
      expect(config.max_retries).to eq(3)
    end

    it 'validates required keys are present' do
      File.write(config_path, { 'notification_channel_id' => '-1004330304115' }.to_yaml)

      expect { described_class.new }.to raise_error(
        WeeklyLocalEvents::ConfigError,
        /Required config key 'telegram_bot_token'/
      )
    end

    it 'raises ConfigError for invalid YAML' do
      File.write(config_path, '{ invalid yaml: [broken')

      expect { described_class.new }.to raise_error(
        WeeklyLocalEvents::ConfigError,
        /Invalid YAML/
      )
    end

    it 'keeps the config file readable after garbage collection' do
      GC.start(full_mark: true, immediate_sweep: true)

      expect(File.exist?(config_path)).to be(true)
      expect(described_class.new.sites).to eq(%w[austin_chronicle do512])
    end
  end

  describe 'ENV overrides' do
    around do |example|
      original = ENV.fetch('TELEGRAM_BOT_TOKEN', nil)
      ENV['TELEGRAM_BOT_TOKEN'] = 'env_override_token'
      example.run
      ENV['TELEGRAM_BOT_TOKEN'] = original
    end

    it 'ENV variables override YAML values' do
      config = described_class.new
      expect(config.telegram_bot_token).to eq('env_override_token')
    end
  end

  describe 'ENV allowlist' do
    around do |example|
      originals = %w[CI PATH_SHOULD_NOT_LEAK FOO_BAR_BAZ].to_h { |k| [k, ENV.fetch(k, nil)] }
      ENV['CI'] = 'true'
      ENV['PATH_SHOULD_NOT_LEAK'] = '/tmp/nope'
      ENV['FOO_BAR_BAZ'] = 'surprise'
      example.run
    ensure
      originals.each { |k, v| v.nil? ? ENV.delete(k) : (ENV[k] = v) }
      ENV.delete('CI')
      ENV.delete('PATH_SHOULD_NOT_LEAK')
      ENV.delete('FOO_BAR_BAZ')
    end

    it 'does not copy arbitrary ENV vars into raw config' do
      config = described_class.new

      expect(config.send(:raw)).not_to have_key('ci')
      expect(config.send(:raw)).not_to have_key('path_should_not_leak')
      expect(config.send(:raw)).not_to have_key('foo_bar_baz')
    end

    it 'keeps unrelated ENV vars from affecting settings' do
      config = described_class.new

      expect(config.log_level).to eq('DEBUG')
      expect(config.sites).to eq(%w[austin_chronicle do512])
    end
  end

  describe 'CSV ENV list normalization' do
    around do |example|
      originals = %w[AUSTIN_EVENT_SITES ENABLED_SCRAPERS].to_h { |k| [k, ENV.fetch(k, nil)] }
      example.run
    ensure
      originals.each { |k, v| v.nil? ? ENV.delete(k) : (ENV[k] = v) }
    end

    it 'parses comma-separated AUSTIN_EVENT_SITES into an array' do
      ENV['AUSTIN_EVENT_SITES'] = 'austin_chronicle, do512, cedar_park'

      config = described_class.new

      expect(config.sites).to eq(%w[austin_chronicle do512 cedar_park])
    end

    it 'parses comma-separated ENABLED_SCRAPERS into an array' do
      ENV['ENABLED_SCRAPERS'] = 'austin_chronicle,visit_cedar_park'

      config = described_class.new

      expect(config.enabled_scrapers).to eq(%w[austin_chronicle visit_cedar_park])
    end

    it 'still accepts YAML array values for sites/enabled_scrapers' do
      File.write(config_path, yaml_content.merge(
        'sites' => %w[austin_chronicle cedar_park],
        'enabled_scrapers' => %w[cedar_park]
      ).to_yaml)

      config = described_class.new

      expect(config.sites).to eq(%w[austin_chronicle cedar_park])
      expect(config.enabled_scrapers).to eq(%w[cedar_park])
    end
  end

  describe '#logger' do
    it 'returns a Logger with the configured level' do
      config = described_class.new
      expect(config.logger).to be_a(Logger)
      expect(config.logger.level).to eq(Logger::DEBUG)
    end
  end

  describe 'fallback to ENV' do
    before do
      File.write(config_path, {
        'notification_channel_id' => 'env_channel',
        'telegram_bot_token' => 'env_token'
      }.to_yaml)
    end

    it 'falls back to ENV when YAML key is nil' do
      allow(File).to receive(:expand_path)
        .with('~/.hermes/weekly_local_events/config.yml')
        .and_return(config_path)

      config = described_class.new
      expect(config.telegram_bot_token).to eq('env_token')
    end
  end

  describe 'cached fixture path' do
    it 'reads cached_fixture_path from YAML' do
      fixture = spec_fixture_path('cached_calendar.html')
      File.write(config_path, yaml_content.merge(
        'cached_fixture_path' => fixture
      ).to_yaml)

      expect(described_class.new.cached_fixture_path).to eq(fixture)
    end

    it 'defaults to nil when no cached fixture is configured' do
      expect(described_class.new.cached_fixture_path).to be_nil
    end
  end

  describe 'Cedar Park calendar opt-in flag' do
    it 'defaults to false' do
      expect(described_class.new.enable_cedar_park_calendar?).to be(false)
    end

    it 'reads true from YAML' do
      File.write(config_path, yaml_content.merge('enable_cedar_park_calendar' => true).to_yaml)

      expect(described_class.new.enable_cedar_park_calendar?).to be(true)
    end

    context 'when set from an ENV override' do
      around do |example|
        original = ENV.fetch('ENABLE_CEDAR_PARK_CALENDAR', nil)
        ENV['ENABLE_CEDAR_PARK_CALENDAR'] = 'true'
        example.run
        ENV['ENABLE_CEDAR_PARK_CALENDAR'] = original
      end

      it 'accepts the string true' do
        expect(described_class.new.enable_cedar_park_calendar?).to be(true)
      end
    end
  end

  describe '.load_env_file' do
    let(:env_file) { Tempfile.new(['dotenv', '.env']) }

    after do
      env_file.close!
    end

    around do |example|
      originals = %w[DOTENV_TEST_VALUE DOTENV_EXISTING_VALUE].to_h { |k| [k, ENV.fetch(k, nil)] }
      example.run
    ensure
      originals.each { |k, v| v.nil? ? ENV.delete(k) : (ENV[k] = v) }
      ENV.delete('DOTENV_TEST_VALUE')
      ENV.delete('DOTENV_EXISTING_VALUE')
    end

    it 'loads values from a temp .env file' do
      File.write(env_file.path, "DOTENV_TEST_VALUE=loaded\n")

      described_class.load_env_file(env_file.path)

      expect(ENV.fetch('DOTENV_TEST_VALUE', nil)).to eq('loaded')
    end

    it 'does not override pre-existing ENV values' do
      ENV['DOTENV_EXISTING_VALUE'] = 'already-set'
      File.write(env_file.path, "DOTENV_EXISTING_VALUE=from-file\n")

      described_class.load_env_file(env_file.path)

      expect(ENV.fetch('DOTENV_EXISTING_VALUE', nil)).to eq('already-set')
    end

    it 'is harmless when the file is missing' do
      expect { described_class.load_env_file('/tmp/definitely-missing-weekly-local-events.env') }
        .not_to raise_error
    end

    it 'uses the project-root .env as the default path' do
      expected = File.join(REPO_ROOT, '.env')

      expect(described_class.default_project_env_path).to eq(expected)
    end
  end

  describe 'constructor behavior' do
    it 'does not auto-load the project .env file' do
      allow(described_class).to receive(:load_env_file)

      described_class.new

      expect(described_class).not_to have_received(:load_env_file)
    end
  end

  describe 'Eventbrite API opt-in configuration' do
    let(:eventbrite_env_keys) do
      %w[EVENTBRITE_PRIVATE_TOKEN EVENTBRITE_CLIENT_ID EVENTBRITE_CLIENT_SECRET EVENTBRITE_SOURCES_PATH
         EVENTBRITE_DISCOVERY_CACHE_PATH EVENTBRITE_DISCOVERY_TTL_DAYS
         EVENTBRITE_DISCOVERY_MAX_PAGES EVENTBRITE_DISCOVERY_MAX_SOURCES]
    end

    around do |example|
      originals = eventbrite_env_keys.to_h { |name| [name, ENV.delete(name)] }
      example.run
    ensure
      originals.each { |name, value| value.nil? ? ENV.delete(name) : (ENV[name] = value) }
    end

    it 'exposes eventbrite_sources from YAML when it is an array' do
      sources = [{ 'type' => 'venue', 'id' => '100', 'endpoint' => '/v3/venues/100/events/' }]
      File.write(config_path, yaml_content.merge('eventbrite_sources' => sources).to_yaml)

      expect(described_class.new.eventbrite_sources).to eq(sources)
    end

    it 'returns nil for eventbrite_sources when not an array' do
      File.write(config_path, yaml_content.merge('eventbrite_sources' => 'nope').to_yaml)

      expect(described_class.new.eventbrite_sources).to be_nil
    end

    it 'reads eventbrite_sources_path from YAML' do
      File.write(config_path, yaml_content.merge('eventbrite_sources_path' => '/tmp/sources.json').to_yaml)

      expect(described_class.new.eventbrite_sources_path).to eq('/tmp/sources.json')
    end

    it 'reads EVENTBRITE_SOURCES_PATH from ENV' do
      ENV['EVENTBRITE_SOURCES_PATH'] = '/tmp/env-sources.json'

      expect(described_class.new.eventbrite_sources_path).to eq('/tmp/env-sources.json')
    end

    it 'is disabled by default' do
      expect(described_class.new.eventbrite_api_enabled?).to be(false)
    end

    it 'is enabled when a private token is present without explicit sources' do
      ENV['EVENTBRITE_PRIVATE_TOKEN'] = 'token'

      expect(described_class.new.eventbrite_api_enabled?).to be(true)
    end

    it 'is disabled when sources are configured but credentials are missing' do
      File.write(config_path, yaml_content.merge('eventbrite_sources_path' => '/tmp/sources.json').to_yaml)

      expect(described_class.new.eventbrite_api_enabled?).to be(false)
    end

    it 'is enabled when private token and sources path are configured' do
      ENV['EVENTBRITE_PRIVATE_TOKEN'] = 'token'
      ENV['EVENTBRITE_SOURCES_PATH'] = '/tmp/sources.json'

      expect(described_class.new.eventbrite_api_enabled?).to be(true)
    end

    it 'is enabled when client id/secret and YAML sources are configured' do
      sources = [{ 'type' => 'venue', 'id' => '100', 'endpoint' => '/v3/venues/100/events/' }]
      File.write(config_path, yaml_content.merge('eventbrite_sources' => sources).to_yaml)
      ENV['EVENTBRITE_CLIENT_ID'] = 'id'
      ENV['EVENTBRITE_CLIENT_SECRET'] = 'secret'

      expect(described_class.new.eventbrite_api_enabled?).to be(true)
    end

    it 'exposes automatic discovery defaults' do
      config = described_class.new

      expect(config.eventbrite_discovery_cache_path)
        .to eq(WeeklyLocalEvents::EventbriteSourceDiscovery::DEFAULT_CACHE_PATH)
      expect(config.eventbrite_discovery_ttl_days).to eq(30)
      expect(config.eventbrite_discovery_max_pages).to eq(1)
      expect(config.eventbrite_discovery_max_sources).to eq(20)
    end

    it 'reads discovery settings from ENV' do
      ENV['EVENTBRITE_DISCOVERY_CACHE_PATH'] = '/tmp/discovered.json'
      ENV['EVENTBRITE_DISCOVERY_TTL_DAYS'] = '3'
      ENV['EVENTBRITE_DISCOVERY_MAX_PAGES'] = '5'
      ENV['EVENTBRITE_DISCOVERY_MAX_SOURCES'] = '8'

      config = described_class.new
      expect(config.eventbrite_discovery_cache_path).to eq('/tmp/discovered.json')
      expect(config.eventbrite_discovery_ttl_days).to eq(3)
      expect(config.eventbrite_discovery_max_pages).to eq(5)
      expect(config.eventbrite_discovery_max_sources).to eq(8)
    end

    it 'does not enable from unrelated lowercased env leakage' do
      # apply_env_overrides lowercases all env keys into raw; ensure an unrelated
      # key does not count as credential/source configuration.
      ENV['EVENTBRITE_SOMETHING_ELSE'] = 'present'

      expect(described_class.new.eventbrite_api_enabled?).to be(false)
    end
  end
end
