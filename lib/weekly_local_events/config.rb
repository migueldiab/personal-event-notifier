# frozen_string_literal: true

require 'yaml'
require 'logger'
require 'weekly_local_events/eventbrite_source_discovery'

module WeeklyLocalEvents
  class Error < StandardError; end

  # Configuration loader for WeeklyLocalEvents.
  #
  # Loads settings from two sources in priority order:
  #   1. ~/.hermes/weekly_local_events/config.yml (primary)
  #   2. Explicitly allowlisted ENV variables (overrides YAML)
  #
  # The CLI loads the project-root .env before constructing Config via
  # +Config.load_env_file+. Direct library users may call that method
  # explicitly; Config#initialize never reads .env automatically, so tests
  # and embedders are not coupled to a developer's local file.
  #
  # Access via: WeeklyLocalEvents.config
  class Config
    DEFAULTS = {
      sites: %w[austin_chronicle do512 community_impact eventbrite_austin eventbrite_api
                visit_cedar_park cedar_park],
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

    # Explicit allowlist of ENV variables that may influence config. Unlisted
    # environment variables (CI, PATH, etc.) are never copied into raw config,
    # which prevents accidental key collisions and keeps the Eventbrite gate
    # explicit (its credential keys are intentionally NOT listed here).
    ENV_ALLOWLIST = {
      'AUSTIN_EVENT_SITES' => :sites,
      'ENABLED_SCRAPERS' => :enabled_scrapers,
      'NOTIFICATION_CHANNEL_ID' => :notification_channel_id,
      'TELEGRAM_BOT_TOKEN' => :telegram_bot_token,
      'LOG_LEVEL' => :log_level,
      'DATE_RANGE_DAYS' => :date_range_days,
      'REQUEST_TIMEOUT' => :request_timeout,
      'REQUEST_DELAY' => :request_delay,
      'MAX_RETRIES' => :max_retries,
      'MAX_EVENTS_PER_BATCH' => :max_events_per_batch,
      'CACHED_FIXTURE_PATH' => :cached_fixture_path,
      'ENABLE_CEDAR_PARK_CALENDAR' => :enable_cedar_park_calendar,
      'EVENTBRITE_SOURCES_PATH' => :eventbrite_sources_path,
      'EVENTBRITE_DISCOVERY_CACHE_PATH' => :eventbrite_discovery_cache_path,
      'EVENTBRITE_DISCOVERY_TTL_DAYS' => :eventbrite_discovery_ttl_days,
      'EVENTBRITE_DISCOVERY_MAX_PAGES' => :eventbrite_discovery_max_pages,
      'EVENTBRITE_DISCOVERY_MAX_SOURCES' => :eventbrite_discovery_max_sources
    }.freeze

    ARRAY_ENV_KEYS = %w[sites enabled_scrapers].freeze

    # Build a config that only carries defaults plus ENV, without requiring the
    # notification credentials the CLI insists on. Scrapers and specs need
    # timeouts, retries and a date range; they must not depend on Telegram keys.
    def self.defaults_only
      new(require_credentials: false)
    end

    # Load the project-root .env file using dotenv's non-overriding semantics
    # (pre-existing ENV values win). This is intentionally NOT called from
    # Config#initialize; CLIs should call it before constructing a Config.
    #
    # @param path [String] path to a dotenv file
    # @return [Hash, nil] the values loaded by Dotenv, or nil when missing
    def self.load_env_file(path = default_project_env_path)
      return nil unless File.exist?(path)

      require 'dotenv'
      Dotenv.load(path)
    end

    # Default .env location: the project root, resolved from this file so it is
    # stable regardless of the caller's working directory.
    #
    # @return [String]
    def self.default_project_env_path
      File.expand_path('../../.env', __dir__)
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

    # Optional explicit Eventbrite API v3 source override.
    # `eventbrite_sources` is expected as a YAML array of source entries
    # (hashes with endpoint/id/type). When absent, `EventbriteApiScraper`
    # discovers Austin venues from the public discovery pages automatically.
    #
    # @return [Array, nil]
    def eventbrite_sources
      value = raw['eventbrite_sources']
      value.is_a?(Array) ? value : nil
    end

    # Optional explicit source file override. When absent, discovery is used.
    #
    # @return [String, nil]
    def eventbrite_sources_path
      value = raw['eventbrite_sources_path']
      return value.to_s unless value.nil? || value.to_s.strip.empty?

      env = ENV.fetch('EVENTBRITE_SOURCES_PATH', nil)
      env.nil? || env.to_s.strip.empty? ? nil : env.to_s
    end

    # Cache file used by automatic venue discovery.
    #
    # @return [String]
    def eventbrite_discovery_cache_path
      value = raw['eventbrite_discovery_cache_path']
      return File.expand_path(value.to_s) unless value.nil? || value.to_s.strip.empty?

      env = ENV.fetch('EVENTBRITE_DISCOVERY_CACHE_PATH', nil)
      return File.expand_path(env.to_s) unless env.nil? || env.to_s.strip.empty?

      EventbriteSourceDiscovery::DEFAULT_CACHE_PATH
    end

    # @return [Integer]
    def eventbrite_discovery_ttl_days
      numeric_config(
        'eventbrite_discovery_ttl_days',
        'EVENTBRITE_DISCOVERY_TTL_DAYS',
        EventbriteSourceDiscovery::DEFAULT_TTL_DAYS
      )
    end

    # @return [Integer]
    def eventbrite_discovery_max_pages
      numeric_config(
        'eventbrite_discovery_max_pages',
        'EVENTBRITE_DISCOVERY_MAX_PAGES',
        EventbriteSourceDiscovery::DEFAULT_MAX_PAGES
      )
    end

    # @return [Integer]
    def eventbrite_discovery_max_sources
      numeric_config(
        'eventbrite_discovery_max_sources',
        'EVENTBRITE_DISCOVERY_MAX_SOURCES',
        EventbriteSourceDiscovery::DEFAULT_MAX_SOURCES
      )
    end

    # Credential gate for the Eventbrite API v3 scraper. Sources are discovered
    # automatically when none are explicitly configured, so credentials alone
    # are enough to enable the source.
    #
    # @return [Boolean]
    def eventbrite_api_enabled?
      eventbrite_credentials_present?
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
      ENV_ALLOWLIST.each do |env_key, config_key|
        next unless ENV.key?(env_key)

        raw[config_key.to_s] = normalize_env_value(config_key.to_s, ENV.fetch(env_key, nil))
      end
    end

    def validate!
      REQUIRED_KEYS.each do |key|
        value = raw[key]
        raise ConfigError, "Required config key '#{key}' is not set" if value.nil? || value.to_s.strip.empty?
      end
    end

    def build_attributes
      @sites = normalize_list(raw['sites'] || DEFAULTS[:sites])
      @enabled_scrapers = normalize_list(raw['enabled_scrapers'] || raw['sites'] || DEFAULTS[:sites])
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

    def normalize_env_value(key, value)
      return parse_csv(value) if ARRAY_ENV_KEYS.include?(key)

      value
    end

    def normalize_list(value)
      case value
      when Array
        value.map(&:to_s)
      when String
        parse_csv(value)
      when nil
        []
      else
        Array(value).map(&:to_s)
      end
    end

    def parse_csv(value)
      value.to_s.split(',').map(&:strip).reject(&:empty?)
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

    def numeric_config(raw_key, env_key, default)
      value = raw[raw_key]
      value = ENV.fetch(env_key, nil) if value.nil? || value.to_s.strip.empty?
      return default if value.nil? || value.to_s.strip.empty?

      number = value.to_f
      number.positive? ? number.to_i : default
    end
  end

  class ConfigError < Error; end
end
