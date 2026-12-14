# frozen_string_literal: true

require 'yaml'
require 'logger'

module WeeklyLocalEvents
  class Error < StandardError; end

  # Configuration loader for WeeklyLocalEvents.
  #
  # Loads settings from three sources in priority order:
  #   1. ~/.hermes/weekly_local_events/config.yml (primary)
  #   2. ENV variables (overrides YAML)
  #   3. .env file in project root (via dotenv)
  #
  # Access via: WeeklyLocalEvents.config
  class Config
    DEFAULTS = {
      sites: %w[austin_chronicle do512 community_impact eventbrite_austin visit_cedar_park cedar_park],
      log_level: 'INFO',
      date_range_days: 7,
      request_timeout: 30,
      request_delay: 2,
      max_retries: 3,
      max_events_per_batch: 10,
      # The live Cedar Park calendar/API host is Cloudflare-blocked; only a
      # dated Wayback snapshot is fetchable. Opt in explicitly so stale
      # archived events are never presented as live in the Sunday digest.
      enable_cedar_park_calendar: false
    }.freeze

    REQUIRED_KEYS = %w[notification_channel_id telegram_bot_token].freeze

    # Build a config that only carries defaults plus ENV, without requiring the
    # notification credentials the CLI insists on. Scrapers and specs need
    # timeouts, retries and a date range; they must not depend on Telegram keys.
    def self.defaults_only
      new(require_credentials: false)
    end

    attr_reader :sites, :enabled_scrapers, :log_level, :date_range_days, :request_timeout,
                :request_delay, :max_retries, :max_events_per_batch, :cached_fixture_path

    def initialize(require_credentials: true)
      @raw = load_from_yaml
      apply_env_overrides
      validate! if require_credentials
      build_attributes
    end

    def notification_channel_id
      raw['notification_channel_id'] || ENV.fetch('NOTIFICATION_CHANNEL_ID', nil)
    end

    def telegram_bot_token
      raw['telegram_bot_token'] || ENV.fetch('TELEGRAM_BOT_TOKEN', nil)
    end

    def notifications_enabled?
      !telegram_bot_token.to_s.strip.empty? && !notification_channel_id.to_s.strip.empty?
    end

    # Opt-in gate for the archived-snapshot Cedar Park calendar source.
    # The live calendar/API paths are Cloudflare-blocked, so this scraper can
    # only return historical Wayback data. Defaults to false (off).
    #
    # @return [Boolean]
    def enable_cedar_park_calendar?
      @enable_cedar_park_calendar
    end

    # Optional Eventbrite API v3 source configuration.
    # `eventbrite_sources` is expected as a YAML array of source entries
    # (hashes with endpoint/id/type). `eventbrite_sources_path` points to a
    # JSON file containing such entries and may be set via ENV.
    #
    # @return [Array, nil]
    def eventbrite_sources
      value = raw['eventbrite_sources']
      value.is_a?(Array) ? value : nil
    end

    # @return [String, nil]
    def eventbrite_sources_path
      value = raw['eventbrite_sources_path']
      return value.to_s unless value.nil? || value.to_s.strip.empty?

      env = ENV.fetch('EVENTBRITE_SOURCES_PATH', nil)
      env.nil? || env.to_s.strip.empty? ? nil : env.to_s
    end

    # Opt-in gate for the Eventbrite API v3 scraper.
    # Requires usable credentials AND at least one configured source entry/path.
    # @return [Boolean]
    def eventbrite_api_enabled?
      eventbrite_credentials_present? && eventbrite_sources_configured?
    end

    def logger
      @logger ||= begin
        level = Logger.const_get(log_level.upcase)
        Logger.new($stdout).tap { |l| l.level = level }
      end
    end

    private

    attr_reader :raw

    def load_from_yaml
      path = default_config_path
      return {} unless File.exist?(path)

      YAML.load_file(path) || {}
    rescue Psych::SyntaxError => e
      raise ConfigError, "Invalid YAML at #{path}: #{e.message}"
    end

    def default_config_path
      File.expand_path('~/.hermes/weekly_local_events/config.yml')
    end

    def apply_env_overrides
      ENV.each do |key, value|
        snake_key = key.downcase
        raw[snake_key] = value
      end
    end

    def validate!
      REQUIRED_KEYS.each do |key|
        value = raw[key]
        raise ConfigError, "Required config key '#{key}' is not set" if value.nil? || value.to_s.strip.empty?
      end
    end

    def build_attributes
      @sites = (raw['sites'] || DEFAULTS[:sites]).dup
      @sites = @sites.map(&:to_s) unless @sites.is_a?(Array)
      @enabled_scrapers = (raw['enabled_scrapers'] || raw['sites'] || DEFAULTS[:sites]).dup
      @enabled_scrapers = @enabled_scrapers.map(&:to_s) unless @enabled_scrapers.is_a?(Array)
      @log_level = (raw['log_level'] || DEFAULTS[:log_level]).to_s.upcase
      @date_range_days = (raw['date_range_days'] || DEFAULTS[:date_range_days]).to_i
      @request_timeout = (raw['request_timeout'] || DEFAULTS[:request_timeout]).to_i
      @request_delay = (raw['request_delay'] || DEFAULTS[:request_delay]).to_i
      @max_retries = (raw['max_retries'] || DEFAULTS[:max_retries]).to_i
      @max_events_per_batch = (raw['max_events_per_batch'] || DEFAULTS[:max_events_per_batch]).to_i
      @cached_fixture_path = raw['cached_fixture_path']
      @enable_cedar_park_calendar = truthy?(
        raw.fetch('enable_cedar_park_calendar', DEFAULTS[:enable_cedar_park_calendar])
      )
    end

    def truthy?(value)
      value == true || value.to_s.strip.casecmp?('true')
    end

    def eventbrite_credentials_present?
      !eventbrite_private_token.to_s.strip.empty? ||
        (!eventbrite_client_id.to_s.strip.empty? && !eventbrite_client_secret.to_s.strip.empty?)
    end

    def eventbrite_private_token
      ENV.fetch('EVENTBRITE_PRIVATE_TOKEN', nil)
    end

    def eventbrite_client_id
      ENV.fetch('EVENTBRITE_CLIENT_ID', nil)
    end

    def eventbrite_client_secret
      ENV.fetch('EVENTBRITE_CLIENT_SECRET', nil)
    end

    def eventbrite_sources_configured?
      sources = eventbrite_sources
      return true if sources.is_a?(Array) && !sources.empty?

      !eventbrite_sources_path.to_s.strip.empty?
    end
  end

  class ConfigError < Error; end
end
