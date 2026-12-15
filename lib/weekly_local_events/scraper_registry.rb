# frozen_string_literal: true

module WeeklyLocalEvents
  # Registry that manages all scraper instances.
  #
  # Provides a central store for scraper classes, auto-registration,
  # and methods to run single or all scrapers with proper error handling.
  #
  # Usage:
  #   registry = ScraperRegistry.new(config)
  #   registry.run_all          # → [Event, ...]
  #   registry.run("austin_chronicle")  # → [Event, ...]
  class ScraperRegistry
    # Hash[String, BaseScraper] - registry of registered scraper instances.
    attr_reader :scraper_classes

    # Array[String] - list of scraper names to run by default.
    #
    # `cedar_park_rss` is deliberately absent: it reads the same CivicEngage
    # feed as the authoritative `cedar_park` source. It stays registered and
    # reachable via #get for explicit opt-in, but the default run must not
    # fetch the same feed twice.
    DEFAULT_SCRAPERS = %w[
      austin_chronicle
      do512
      community_impact
      eventbrite_austin
      eventbrite_api
      acl_live
      stubbss
      paramount_austin
      visit_cedar_park
      cedar_park
    ].freeze

    # Sources gated by a config predicate. Eventbrite API needs credentials;
    # its venue sources are discovered automatically. The archived Cedar Park
    # calendar stays strictly opt-in.
    OPT_IN_SCRAPERS = {
      'cedar_park_calendar' => :enable_cedar_park_calendar?,
      'eventbrite_api' => :eventbrite_api_enabled?
    }.freeze

    # Map of scraper names to their class constants.
    KNOWN_SCRAPERS = {
      'austin_chronicle' => 'WeeklyLocalEvents::Scrapers::AustinChronicleScraper',
      'austin_chronicle_rss' => 'WeeklyLocalEvents::Scrapers::AustinChronicleRSSScraper',
      'austin_chronicle_combined' => 'WeeklyLocalEvents::Scrapers::AustinChronicleCombinedScraper',
      'do512' => 'WeeklyLocalEvents::Scrapers::Do512Scraper',
      'community_impact' => 'WeeklyLocalEvents::Scrapers::CommunityImpactScraper',
      'eventbrite_austin' => 'WeeklyLocalEvents::Scrapers::EventbriteAustinScraper',
      'acl_live' => 'WeeklyLocalEvents::Scrapers::ACLLiveScraper',
      'stubbss' => 'WeeklyLocalEvents::Scrapers::StubbssScraper',
      'paramount_austin' => 'WeeklyLocalEvents::Scrapers::ParamountAustinScraper',
      'visit_cedar_park' => 'WeeklyLocalEvents::Scrapers::VisitCedarParkScraper',
      'cedar_park_rss' => 'WeeklyLocalEvents::Scrapers::CedarParkRssScraper',
      'cedar_park' => 'WeeklyLocalEvents::Scrapers::CedarParkScraper',
      # Archived Wayback snapshot only — opt-in, never a live source:
      # the live calendar/API host is Cloudflare-blocked.
      'cedar_park_calendar' => 'WeeklyLocalEvents::Scrapers::CedarParkCalendarScraper',
      # Authenticated Eventbrite API v3. Credential-gated; venues are discovered
      # automatically unless an explicit source override is configured.
      'eventbrite_api' => 'WeeklyLocalEvents::Scrapers::EventbriteApiScraper'
    }.freeze

    def initialize(config = nil)
      @config = config
      @scraper_classes = {}
      register_all
    end

    # Register a scraper class by name.
    #
    # @param name [String, Symbol] the scraper identifier
    # @param klass [Class] the scraper class (must be a subclass of BaseScraper)
    # @return [nil]
    # @raise [ArgumentError] if klass is not a subclass of BaseScraper
    def register(name, klass)
      unless klass.ancestors.include?(::WeeklyLocalEvents::BaseScraper)
        raise ArgumentError, "#{klass} is not a subclass of BaseScraper"
      end

      key = name.to_s
      @scraper_classes[key] = klass
    end

    # Auto-register all known scrapers from KNOWN_SCRAPERS.
    #
    # Only registers classes that exist (resolves NameError gracefully).
    # Gated sources are skipped unless their config predicate is enabled.
    #
    # @return [nil]
    def register_all
      KNOWN_SCRAPERS.each do |name, class_name|
        next if opt_in_scraper?(name) && !opt_in_enabled?(name)

        begin
          klass = Object.const_get(class_name)
          register(name, klass)
        rescue NameError
          # Scraper class not yet loaded or defined — skip silently.
          nil
        end
      end
    end

    # Retrieve a scraper instance by name.
    #
    # @param name [String, Symbol] the scraper identifier
    # @return [BaseScraper] a new instance of the scraper
    # @raise [NotFoundError] if the scraper is not registered
    def get(name)
      key = name.to_s
      klass = @scraper_classes[key]
      raise ::WeeklyLocalEvents::NotFoundError, "Scraper '#{name}' is not registered" unless klass

      klass.new(@config)
    end

    # Return all registered scraper instances.
    #
    # @return [Array<BaseScraper>]
    def all
      @scraper_classes.map do |_name, klass|
        klass.new(@config)
      end
    end

    # Return only the scrapers enabled in config (config.sites / config.enabled_scrapers).
    #
    # Falls back to DEFAULT_SCRAPERS when no config or source list is available.
    # An explicitly empty source list keeps the legacy "run everything" behavior.
    #
    # @return [Array<BaseScraper>]
    def active
      enabled = enabled_scrapers
      return all if enabled.empty?

      all.select { |scraper| enabled.include?(scraper.name) }
    end

    # Run a single scraper by name and return its events.
    #
    # Handles errors gracefully: logs the error and returns an empty array
    # if the scraper fails.
    #
    # @param name [String, Symbol] the scraper identifier
    # @return [Array<Event>]
    # @raise [NotFoundError] if the scraper is not registered
    def run(name)
      # Let lookup errors surface so callers can detect an unknown name;
      # only failures raised by the scraper itself are handled gracefully.
      scraper = get(name)

      begin
        scraper.scrape
      rescue StandardError => e
        log_error "Scraper '#{name}' failed: #{e.class} - #{e.message}"
        []
      end
    end

    # Run all registered scrapers and merge results.
    #
    # Each scraper runs independently; failures are logged but do not
    # stop processing other scrapers.
    #
    # @return [Array<Event>] merged events from all scrapers
    def run_all
      all.flat_map do |scraper|
        run(scraper.name)
      end
    end

    # Run only the active (enabled) scrapers and merge results.
    #
    # Respects config.sites (or config.enabled_scrapers if set), falling back
    # to DEFAULT_SCRAPERS when no config or source list is available.
    # An explicitly empty source list still runs all registered scrapers.
    #
    # @return [Array<Event>] merged events from active scrapers
    def run_active
      active.flat_map do |scraper|
        run(scraper.name)
      end
    end

    private

    def opt_in_scraper?(name)
      OPT_IN_SCRAPERS.key?(name)
    end

    def opt_in_enabled?(name)
      flag = OPT_IN_SCRAPERS.fetch(name)
      @config.respond_to?(flag) && @config.public_send(flag) == true
    end

    # Determine which scraper names are enabled based on config.
    #
    # @return [Array<String>]
    def enabled_scrapers
      return DEFAULT_SCRAPERS unless @config

      # Prefer config.enabled_scrapers if it exists, fall back to config.sites
      if @config.respond_to?(:enabled_scrapers)
        @config.enabled_scrapers.map(&:to_s)
      elsif @config.respond_to?(:sites)
        @config.sites.map(&:to_s)
      else
        DEFAULT_SCRAPERS
      end
    end

    def log_info(msg)
      @config&.logger&.info("[ScraperRegistry] #{msg}")
    end

    def log_error(msg)
      @config&.logger&.error("[ScraperRegistry] #{msg}")
    end
  end
end
