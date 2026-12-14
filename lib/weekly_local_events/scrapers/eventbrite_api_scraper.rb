# frozen_string_literal: true

require 'weekly_local_events/base_scraper'
require 'weekly_local_events/event'
require 'weekly_local_events/venue'
require 'weekly_local_events/eventbrite_client'
require 'weekly_local_events/eventbrite_api_client'
require 'weekly_local_events/scrapers/eventbrite_scraper'

module WeeklyLocalEvents
  module Scrapers
    # BaseScraper adapter that wires the authenticated Eventbrite API v3 stack
    # into the scraper registry. Opt-in only: it requires credentials and an
    # explicit source list/path and is never registered by default.
    class EventbriteApiScraper < BaseScraper
      SOURCE_NAME = 'eventbrite_api'

      # @param config [Config, Hash, nil] scraper configuration
      # @param scraper [WeeklyLocalEvents::Scrapers::EventbriteScraper, nil]
      #   injectable inner scraper (used by tests)
      # @param api_client [EventbriteApiClient, nil] injectable API client
      def initialize(config = nil, scraper: nil, api_client: nil)
        @source_config = config
        cfg = config.is_a?(Hash) ? config.dup : {}
        cfg[:name] = SOURCE_NAME
        super(cfg)
        @inner_scraper = scraper
        @api_client = api_client
      end

      # Fetch events via the Eventbrite API and convert them to Event objects.
      #
      # @return [Array<Event>]
      def events
        sources = resolved_sources
        unless sources_configured?(sources)
          log_warn 'eventbrite_api skipped: no eventbrite_sources or EVENTBRITE_SOURCES_PATH configured'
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
        cfg = @source_config
        return cfg.eventbrite_sources if cfg.respond_to?(:eventbrite_sources) && !blank_sources?(cfg.eventbrite_sources)

        # Support Hash config too.
        if cfg.is_a?(Hash)
          value = cfg[:eventbrite_sources] || cfg['eventbrite_sources']
          return value unless blank_sources?(value)
        end

        path = resolved_sources_path
        return path unless path.to_s.strip.empty?

        nil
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

      def log_warn(msg)
        logger = if @source_config.respond_to?(:logger)
                   @source_config.logger
                 else
                   @config.logger
                 end
        logger&.warn("[#{SOURCE_NAME}] #{msg}")
      end
    end
  end
end
