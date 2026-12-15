# frozen_string_literal: true

require 'fileutils'
require 'httparty'
require 'json'
require 'time'
require 'weekly_local_events/version'

module WeeklyLocalEvents
  # Discovers public Eventbrite venues from the Austin discovery pages.
  #
  # Eventbrite's API v3 no longer exposes a city-wide event search, so the
  # authenticated scraper needs venue or organizer endpoints. Rather than
  # maintaining a manual list, this class reads the public Austin listing
  # pages, extracts the primary venue IDs embedded in them, and keeps the most
  # frequently occurring venues as API source entries. Results are cached with
  # a TTL so a weekly run does not rediscover every time.
  class EventbriteSourceDiscovery
    BASE_URL = 'https://www.eventbrite.com'
    DEFAULT_LISTING_PATHS = %w[
      /d/tx--austin/events/
      /d/tx--austin/artist-market/
      /d/tx--austin/festivals/
      /d/tx--austin/community/
      /d/tx--austin/free/
      /d/tx--austin/food-and-drink/
      /d/tx--austin/music/
      /d/tx--austin/charity-and-causes/
    ].freeze
    DEFAULT_LISTING_URLS = DEFAULT_LISTING_PATHS.map { |path| "#{BASE_URL}#{path}" }.freeze
    DEFAULT_MAX_PAGES = 1
    DEFAULT_MAX_SOURCES = 20
    DEFAULT_TTL_DAYS = 30
    DEFAULT_CACHE_PATH = File.expand_path(
      '~/.hermes/weekly_local_events/eventbrite_discovered_sources.json'
    )
    USER_AGENT = "WeeklyLocalEvents/#{VERSION} (https://github.com/madrax/weekly-local-events)".freeze
    VENUE_ID_PATTERN = /"primary_venue_id"\s*:\s*"(\d+)"/

    attr_reader :listing_urls, :max_pages, :max_sources, :cache_path, :ttl_days

    # @param listing_urls [Array<String>] public Eventbrite discovery pages
    # @param max_pages [Integer] pages to inspect per discovery listing
    # @param max_sources [Integer] cap on discovered venue sources
    # @param cache_path [String] JSON file used to cache discovered sources
    # @param ttl_days [Numeric] cache lifetime in days
    # @param logger [Logger, nil] optional logger
    # @param fetcher [#call, nil] injectable page fetcher (used by tests)
    # @param clock [#call] injectable UTC clock
    # rubocop:disable-next Metrics/ParameterLists
    def initialize(listing_urls: DEFAULT_LISTING_URLS, max_pages: DEFAULT_MAX_PAGES,
                   max_sources: DEFAULT_MAX_SOURCES, cache_path: DEFAULT_CACHE_PATH,
                   ttl_days: DEFAULT_TTL_DAYS, logger: nil, fetcher: nil,
                   clock: -> { Time.now.utc })
      @listing_urls = Array(listing_urls)
      @max_pages = [max_pages.to_i, 1].max
      @max_sources = [max_sources.to_i, 0].max
      @cache_path = File.expand_path(cache_path)
      @ttl_days = ttl_days.to_f
      @logger = logger
      @fetcher = fetcher || method(:fetch_listing_page)
      @clock = clock
    end

    # Return discovered venue sources, using a fresh cache when available.
    #
    # @return [Array<Hash>] source entries accepted by EventbriteScraper
    def discover
      fresh = cache.read(fresh_only: true)
      return fresh if fresh

      sources = discover_live_sources
      if sources.empty?
        stale = cache.read(fresh_only: false)
        log_warn 'Eventbrite venue discovery found no venues; using stale cache' if stale
        return stale || []
      end

      cache.write(sources, listing_urls: listing_urls)
      sources
    end

    # Fetch the configured listing pages and rank venue IDs by how often they
    # appear. The ranking favors busy venues without requiring an API call for
    # every candidate.
    #
    # @return [Array<Hash>]
    def discover_live_sources
      counts = venue_counts
      top = counts.sort_by { |id, count| [-count, id.to_i] }.first(max_sources)
      top.map { |id, _count| source_for(id) }
    end

    private

    def venue_counts
      listing_urls.each_with_object(Hash.new(0)) do |listing_url, counts|
        (1..max_pages).each do |page|
          html = @fetcher.call(url_for(listing_url, page)).to_s
          break if html.strip.empty?

          html.scan(VENUE_ID_PATTERN) { |(id)| counts[id.to_s] += 1 }
        end
      end
    end

    def source_for(id)
      {
        'type' => 'venue',
        'id' => id.to_s,
        'endpoint' => "/v3/venues/#{id}/events/"
      }
    end

    def url_for(listing_url, page)
      page.to_i <= 1 ? listing_url : "#{listing_url}?page=#{page}"
    end

    def cache
      @cache ||= EventbriteDiscoveryCache.new(
        path: cache_path,
        ttl_days: ttl_days,
        logger: @logger,
        clock: @clock
      )
    end

    def fetch_listing_page(url)
      response = HTTParty.get(
        url,
        headers: {
          'User-Agent' => USER_AGENT,
          'Accept' => 'text/html,application/xhtml+xml',
          'Accept-Language' => 'en-US,en;q=0.9'
        },
        timeout: 30
      )
      return '' unless response.success?

      response.body
    rescue StandardError => e
      log_warn "Eventbrite discovery page #{url} failed: #{e.class} - #{e.message}"
      ''
    end

    def log_warn(message)
      @logger&.warn("[eventbrite_api] #{message}")
    end
  end

  # JSON-backed TTL cache for discovered Eventbrite venue sources.
  class EventbriteDiscoveryCache
    def initialize(path:, ttl_days:, clock:, logger: nil)
      @path = path
      @ttl_days = ttl_days.to_f
      @clock = clock
      @logger = logger
    end

    # @param fresh_only [Boolean] ignore entries older than the TTL
    # @return [Array<Hash>, nil]
    def read(fresh_only:)
      return nil unless File.file?(@path)

      payload = JSON.parse(File.read(@path, encoding: 'UTF-8'))
      sources = payload['sources']
      return nil unless sources.is_a?(Array) && !sources.empty?
      return sources unless fresh_only

      timestamp = Time.parse(payload['discovered_at'].to_s)
      return sources if (@clock.call - timestamp) <= (@ttl_days * 86_400)

      nil
    rescue JSON::ParserError, SystemCallError, ArgumentError, TypeError
      nil
    end

    def write(sources, listing_urls:)
      FileUtils.mkdir_p(File.dirname(@path))
      payload = {
        'discovered_at' => @clock.call.utc.iso8601,
        'listing_urls' => listing_urls,
        'count' => sources.length,
        'sources' => sources
      }
      File.write(@path, JSON.pretty_generate(payload), encoding: 'UTF-8')
    rescue SystemCallError => e
      @logger&.warn("[eventbrite_api] Could not write discovery cache #{@path}: #{e.message}")
    end
  end
end
