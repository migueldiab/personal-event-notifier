# frozen_string_literal: true

require 'weekly_local_events/base_scraper'
require 'weekly_local_events/event'
require 'weekly_local_events/venue'
require 'weekly_local_events/eventbrite_client'
require 'weekly_local_events/eventbrite_api_client'
require 'weekly_local_events/eventbrite_source_discovery'
require 'weekly_local_events/scrapers/eventbrite_scraper'

module WeeklyLocalEvents
  module Scrapers
    # BaseScraper adapter that wires the authenticated Eventbrite API v3 stack
    # into the scraper registry. Credential-gated: when credentials are present
    # it discovers Austin venues automatically, while an explicit source list
    # or path remains available as an override.
    class EventbriteApiScraper < BaseScraper
      SOURCE_NAME = 'eventbrite_api'

      # @param config [Config, Hash, nil] scraper configuration
      # @param scraper [WeeklyLocalEvents::Scrapers::EventbriteScraper, nil]
      #   injectable inner scraper (used by tests)
      # @param api_client [EventbriteApiClient, nil] injectable API client
      # @param discovery [EventbriteSourceDiscovery, nil] injectable discovery
      def initialize(config = nil, scraper: nil, api_client: nil, discovery: nil)
        @source_config = config
        cfg = config.is_a?(Hash) ? config.dup : {}
        cfg[:name] = SOURCE_NAME
        super(cfg)
        @inner_scraper = scraper
        @api_client = api_client
        @discovery = discovery
      end

      # Fetch events via the Eventbrite API and convert them to Event objects.
      #
      # @return [Array<Event>]
      def events
        sources = resolved_sources
        unless sources_configured?(sources)
          log_warn 'eventbrite_api skipped: no Eventbrite venue sources available'
          return []
        end

        inner = @inner_scraper || build_scraper(sources)
        return [] unless inner

        raw_events = inner.fetch_events(sources: sources, date_range: configured_date_range)
        raw_events.filter_map { |hash| build_event(hash) }
      rescue WeeklyLocalEvents::Scrapers::EventbriteScraper::TokenExpired,
             WeeklyLocalEvents::Scrapers::EventbriteScraper::NoVenuesFound,
             WeeklyLocalEvents::EventbriteApiClient::Error,
             StandardError => e
        # Keep the digest resilient: expected and unexpected source/parse issues
        # should not take down the run, but log with class for diagnosis.
        log_warn "eventbrite_api failed: #{e.class} - #{e.message}"
        []
      end

      private

      def build_scraper(sources)
        client = @api_client || build_api_client
        unless client
          log_warn 'eventbrite_api skipped: missing Eventbrite credentials'
          return nil
        end

        WeeklyLocalEvents::Scrapers::EventbriteScraper.new(
          api_client: client,
          sources: sources
        )
      end

      def build_api_client
        eb_client = EventbriteClient.from_env
        return nil unless eb_client.configured?

        EventbriteApiClient.new(client: eb_client)
      end

      def resolved_sources
        explicit = explicit_sources
        return explicit unless blank_sources?(explicit)

        discover_sources
      end

      def explicit_sources
        cfg = @source_config
        return cfg.eventbrite_sources if cfg.respond_to?(:eventbrite_sources) && !blank_sources?(cfg.eventbrite_sources)

        # Support Hash config too.
        if cfg.is_a?(Hash)
          value = cfg[:eventbrite_sources] || cfg['eventbrite_sources']
          return value unless blank_sources?(value)
        end

        path = resolved_sources_path
        path unless path.to_s.strip.empty?
      end

      def discover_sources
        sources = Array(discovery.discover)
        log_info "eventbrite_api discovered #{sources.length} Eventbrite venue sources" unless sources.empty?
        sources
      rescue StandardError => e
        log_warn "eventbrite_api discovery failed: #{e.class} - #{e.message}"
        nil
      end

      def discovery
        @discovery ||= EventbriteSourceDiscovery.new(
          cache_path: config_value(
            :eventbrite_discovery_cache_path,
            EventbriteSourceDiscovery::DEFAULT_CACHE_PATH
          ),
          ttl_days: config_value(
            :eventbrite_discovery_ttl_days,
            EventbriteSourceDiscovery::DEFAULT_TTL_DAYS
          ),
          max_pages: config_value(
            :eventbrite_discovery_max_pages,
            EventbriteSourceDiscovery::DEFAULT_MAX_PAGES
          ),
          max_sources: config_value(
            :eventbrite_discovery_max_sources,
            EventbriteSourceDiscovery::DEFAULT_MAX_SOURCES
          ),
          logger: discovery_logger
        )
      end

      def config_value(key, default)
        cfg = @source_config
        if cfg.respond_to?(key)
          value = cfg.public_send(key)
          return value unless blank_config_value?(value)
        end

        if cfg.is_a?(Hash)
          value = cfg[key] || cfg[key.to_s]
          return value unless blank_config_value?(value)
        end

        default
      end

      def blank_config_value?(value)
        value.nil? || (value.respond_to?(:strip) && value.strip.empty?)
      end

      def discovery_logger
        return @source_config.logger if @source_config.respond_to?(:logger)

        @config.logger
      end

      def resolved_sources_path
        cfg = @source_config
        if cfg.respond_to?(:eventbrite_sources_path)
          value = cfg.eventbrite_sources_path
          return value unless value.to_s.strip.empty?
        end

        if cfg.is_a?(Hash)
          value = cfg[:eventbrite_sources_path] || cfg['eventbrite_sources_path']
          return value unless value.to_s.strip.empty?
        end

        ENV.fetch('EVENTBRITE_SOURCES_PATH', nil)
      end

      def sources_configured?(sources)
        return false if sources.nil?
        return !sources.empty? if sources.is_a?(Array)
        return !sources.to_s.strip.empty? if sources.is_a?(String)

        !sources.to_s.strip.empty?
      end

      def blank_sources?(sources)
        return true if sources.nil?
        return sources.empty? if sources.is_a?(Array)

        sources.to_s.strip.empty?
      end

      def configured_date_range
        (date_range.start_date.to_date)..(date_range.end_date.to_date)
      end

      def build_event(hash)
        return nil unless hash.is_a?(Hash)

        title = string_or_nil(hash[:title] || hash['title'])
        url = string_or_nil(hash[:ticket_url] || hash['ticket_url'] || hash[:url] || hash['url'])
        start_date = hash[:start_date] || hash['start_date']
        venue = build_venue(hash)
        return nil if title.nil? || url.nil? || start_date.nil? || venue.nil?

        price_cents = hash[:price_cents] || hash['price_cents']
        is_free = hash.key?(:is_free) ? hash[:is_free] : hash['is_free']
        price = price_string(hash[:price] || hash['price'], price_cents, is_free)

        Event.new(
          title: title,
          date: start_date,
          venue: venue,
          url: url,
          source: SOURCE_NAME,
          description: string_or_nil(hash[:description] || hash['description']),
          price: price,
          price_cents: price_cents,
          currency: (hash[:currency] || hash['currency'] || 'USD').to_s,
          is_free: is_free
        )
      rescue ArgumentError, EventParseError
        nil
      end

      def build_venue(hash)
        name = string_or_nil(hash[:venue_name] || hash['venue_name'])
        return nil if name.nil?

        Venue.new(
          name: name,
          address: string_or_nil(hash[:venue_address] || hash['venue_address'])
        )
      end

      def price_string(price, price_cents, is_free)
        return 'Free' if is_free == true || (price_cents.respond_to?(:zero?) && price_cents.zero?)

        value = price.to_s.strip
        value.empty? ? nil : value
      end

      def string_or_nil(value)
        return nil if value.nil?

        text = value.to_s.strip
        text.empty? ? nil : text
      end

      def log_info(msg)
        discovery_logger&.info("[#{SOURCE_NAME}] #{msg}")
      end

      def log_warn(msg)
        discovery_logger&.warn("[#{SOURCE_NAME}] #{msg}")
      end
    end
  end
end
