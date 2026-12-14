# frozen_string_literal: true

require 'spec_helper'
require 'json'
require 'tmpdir'
require 'webmock/rspec'
require 'weekly_local_events/scrapers/do512_scraper'

RSpec.describe WeeklyLocalEvents::Scrapers::Do512Scraper do
  subject(:scraper) { described_class.new(config) }

  let(:config) { WeeklyLocalEvents::Config.defaults_only }
  let(:date_range) { WeeklyLocalEvents::DateRange.from_days(3) }
  let(:config_with_range) do
    { name: 'do512', base_url: 'https://www.do512.com',
      date_range: date_range, user_agent: 'TestBot/1.0', rate_limit_delay: 0.1, pages: 2 }
  end
  let(:scraper_with_range) { described_class.new(config_with_range) }

  let(:sample_html) do
    <<~HTML
      <div class="ds-listing event-card ds-event-category-live-music" data-ds-ga-label="day" data-permalink="/events/2026/11/25/diles-que-no-me-maten-tickets" itemprop="event" itemscope="" itemtype="http://schema.org/Event">
        <a href="/events/2026/11/25/diles-que-no-me-maten-tickets" itemprop="url" class="ds-listing-event-title url summary">
          <span class="ds-byline">Resound Presents:</span>
          <span class="ds-listing-event-title-text" itemprop="name">Diles que no me maten</span>
        </a>
        <div class="ds-venue-name" itemprop="location" itemscope="" itemtype="http://schema.org/Place">
          <a href="/venues/29th-street-ballroom" itemprop="url"><span itemprop="name">29th Street Ballroom</span></a>
        </div>
        <div class="ds-event-time dtstart">7:00PM (doors)</div>
        <meta itemprop="startDate" datetime="2026-11-25T19:00">
      </div>
    HTML
  end

  let(:sample_html_free) do
    <<~HTML
      <div class="ds-listing event-card ds-event-category-live-music" data-permalink="/events/2026/11/25/drinksgiving-2026-tickets">
        <a href="/events/2026/11/25/drinksgiving-2026-tickets" itemprop="url" class="ds-listing-event-title url summary">
          <span class="ds-byline">Hotel Vegas presents</span>
          <span class="ds-listing-event-title-text">Drinksgiving 2026: Spirals, SHWING!</span>
        </a>
        <ul class="ds-listing-banners">
          <li class="ds-listing-soldout"><span>Free</span></li>
        </ul>
        <div class="ds-venue-name" itemprop="location">
          <a href="/venues/hotel-vegas"><span itemprop="name">Hotel Vegas</span></a>
        </div>
        <div class="ds-event-time dtstart">8:00PM</div>
        <meta itemprop="startDate" datetime="2026-11-25T20:00">
      </div>
    HTML
  end

  let(:sample_html_multiple) do
    <<~HTML
      <div class="ds-listing event-card ds-event-category-live-music" data-permalink="/events/2026/11/25/event-one">
        <a href="/events/2026/11/25/event-one" itemprop="url" class="ds-listing-event-title url summary">
          <span class="ds-listing-event-title-text">Event One</span>
        </a>
        <div class="ds-venue-name"><a><span itemprop="name">Venue A</span></a></div>
        <div class="ds-event-time dtstart">7:00PM</div>
        <meta itemprop="startDate" datetime="2026-11-25T19:00">
      </div>
      <div class="ds-listing event-card ds-event-category-art-culture" data-permalink="/events/2026/11/26/event-two">
        <a href="/events/2026/11/26/event-two" itemprop="url" class="ds-listing-event-title url summary">
          <span class="ds-listing-event-title-text">Event Two</span>
        </a>
        <div class="ds-venue-name"><a><span itemprop="name">Venue B</span></a></div>
        <div class="ds-event-time dtstart">3:00PM</div>
        <meta itemprop="startDate" datetime="2026-11-26T15:00">
      </div>
    HTML
  end

  describe '#initialize' do
    it 'sets the name to do512' do
      expect(scraper.name).to eq('do512')
    end

    it 'sets the base_url to the Do512 URL' do
      expect(scraper.base_url).to eq('https://www.do512.com')
    end

    it 'sets a proper user agent' do
      expect(scraper.user_agent).to be_a(String)
      expect(scraper.user_agent.length).to be > 10
    end

    it 'sets rate_limit_delay to 6.0 (~10 req/min)' do
      expect(scraper.rate_limit_delay).to eq(6.0)
    end

    it 'inherits from BaseScraper' do
      expect(scraper).to be_a(WeeklyLocalEvents::BaseScraper)
    end
  end

  describe '#parse_response' do
    it 'parses event listings from HTML' do
      events = scraper.parse_response(sample_html)
      expect(events).to be_an(Array)
      expect(events.size).to eq(1)
    end

    it 'extracts title from event listings' do
      events = scraper.parse_response(sample_html)
      expect(events[0].title).to eq('Diles que no me maten')
    end

    it 'extracts date from event listings' do
      events = scraper.parse_response(sample_html)
      expect(events[0].date).to eq(Date.new(2026, 11, 25))
    end

    it 'extracts time from event listings' do
      events = scraper.parse_response(sample_html)
      expect(events[0].time).to eq('19:00')
    end

    it 'extracts venue from event listings' do
      events = scraper.parse_response(sample_html)
      expect(events[0].venue.name).to eq('29th Street Ballroom')
    end

    it 'extracts URL from event listings' do
      events = scraper.parse_response(sample_html)
      expect(events[0].url).to eq('https://www.do512.com/events/2026/11/25/diles-que-no-me-maten-tickets')
    end

    it 'extracts description from byline' do
      events = scraper.parse_response(sample_html)
      expect(events[0].description).to eq('Resound Presents:')
    end

    it 'handles free events' do
      events = scraper.parse_response(sample_html_free)
      expect(events[0].price).to eq('Free')
      expect(events[0].price_cents).to eq(0)
    end

    it 'parses multiple events' do
      events = scraper.parse_response(sample_html_multiple)
      expect(events.size).to eq(2)
      expect(events[0].title).to eq('Event One')
      expect(events[1].title).to eq('Event Two')
    end

    it 'handles missing time gracefully' do
      html_no_time = <<~HTML
        <div class="ds-listing event-card" data-permalink="/events/2026/11/25/no-time">
          <a href="/events/2026/11/25/no-time" class="ds-listing-event-title url summary">
            <span class="ds-listing-event-title-text">No Time Event</span>
          </a>
          <div class="ds-venue-name"><a><span itemprop="name">Some Venue</span></a></div>
        </div>
      HTML
      events = scraper.parse_response(html_no_time)
      expect(events.size).to eq(1)
      expect(events[0].title).to eq('No Time Event')
    end

    it 'handles missing venue gracefully' do
      html_no_venue = <<~HTML
        <div class="ds-listing event-card" data-permalink="/events/2026/11/25/no-venue">
          <a href="/events/2026/11/25/no-venue" class="ds-listing-event-title url summary">
            <span class="ds-listing-event-title-text">No Venue Event</span>
          </a>
          <div class="ds-event-time dtstart">7:00PM</div>
        </div>
      HTML
      events = scraper.parse_response(html_no_venue)
      expect(events.size).to eq(1)
      expect(events[0].title).to eq('No Venue Event')
      expect(events[0].venue).to be_nil
    end

    it 'returns empty array for empty HTML' do
      events = scraper.parse_response('<html><body></body></html>')
      expect(events).to be_empty
    end

    it 'returns empty array for nil input' do
      events = scraper.parse_response(nil)
      expect(events).to be_empty
    end

    it 'skips events without a title' do
      html_no_title = <<~HTML
        <div class="ds-listing event-card" data-permalink="/events/2026/11/25/no-title">
          <div class="ds-venue-name"><a><span itemprop="name">Some Venue</span></a></div>
        </div>
      HTML
      events = scraper.parse_response(html_no_title)
      expect(events).to be_empty
    end
  end

  describe '#events' do
    it 'returns an array of Event objects' do
      stub_request(:get, %r{https://www\.do512\.com/events})
        .to_return(status: 200, body: sample_html, headers: { 'Content-Type' => 'text/html' })

      events = scraper_with_range.events
      expect(events).to be_an(Array)
      expect(events).to all(be_a(WeeklyLocalEvents::Event))
    end

    it 'handles network failures gracefully' do
      stub_request(:get, %r{https://www\.do512\.com/events})
        .to_raise(Errno::ECONNREFUSED)

      events = scraper_with_range.events
      expect(events).to be_an(Array)
      expect(events).to be_empty
    end

    it 'handles HTTP 404 gracefully' do
      stub_request(:get, %r{https://www\.do512\.com/events})
        .to_return(status: 404)

      events = scraper_with_range.events
      expect(events).to be_an(Array)
      expect(events).to be_empty
    end

    it 'handles HTTP 429 (rate limit) gracefully' do
      stub_request(:get, %r{https://www\.do512\.com/events})
        .to_return(status: 429)

      events = scraper_with_range.events
      expect(events).to be_an(Array)
      expect(events).to be_empty
    end
  end

  describe '#build_events_url' do
    it 'builds correct URL for page 1' do
      url = scraper.send(:build_events_url, 1)
      expect(url).to eq('https://www.do512.com/events')
    end

    it 'adds page parameter for pagination' do
      url = scraper.send(:build_events_url, 3)
      expect(url).to eq('https://www.do512.com/events/?page=3')
    end

    it 'treats max_pages as a hard ceiling' do
      limited = described_class.new(rate_limit_delay: 0, pages: 5, max_pages: 1)
      stub_request(:get, 'https://www.do512.com/events')
        .to_return(status: 200, body: File.read(File.expand_path('../../../fixtures/do512_page1.html', __dir__)))

      expect(limited.events.size).to eq(3)
      expect(limited.pages_scraped).to eq(1)
    end
  end

  describe '#normalize_price' do
    it 'handles free events' do
      expect(scraper.normalize_price('Free')).to eq(0)
      expect(scraper.normalize_price('FREE')).to eq(0)
    end

    it 'handles simple prices' do
      expect(scraper.normalize_price('$15')).to eq(1500)
      expect(scraper.normalize_price('10')).to eq(1000)
    end
  end

  describe '#normalize_time' do
    it 'converts 12h to 24h format' do
      expect(scraper.normalize_time('7:00 PM')).to eq('19:00')
      expect(scraper.normalize_time('3:00 PM')).to eq('15:00')
    end

    it 'handles midnight and noon' do
      expect(scraper.normalize_time('12:00 AM')).to eq('00:00')
      expect(scraper.normalize_time('12:00 PM')).to eq('12:00')
    end
  end

  describe '#extract_category' do
    it 'extracts category from card class' do
      html = <<~HTML
        <div class="ds-listing event-card ds-event-category-live-music" data-permalink="/events/2026/11/25/test">
          <a class="ds-listing-event-title"><span class="ds-listing-event-title-text">Test</span></a>
        </div>
      HTML
      events = scraper.parse_response(html)
      expect(events[0].category).to eq('Live: Music')
    end

    it 'extracts variety-other category' do
      html = <<~HTML
        <div class="ds-listing event-card ds-event-category-variety-other" data-permalink="/events/2026/11/25/test">
          <a class="ds-listing-event-title"><span class="ds-listing-event-title-text">Test</span></a>
        </div>
      HTML
      events = scraper.parse_response(html)
      expect(events[0].category).to eq('Variety: Other')
    end

    it 'returns nil for unknown category' do
      html = <<~HTML
        <div class="ds-listing event-card" data-permalink="/events/2026/11/25/test">
          <a class="ds-listing-event-title"><span class="ds-listing-event-title-text">Test</span></a>
        </div>
      HTML
      events = scraper.parse_response(html)
      expect(events[0].category).to be_nil
    end
  end

  describe '#extract_is_free' do
    it 'detects free events via banner' do
      events = scraper.parse_response(sample_html_free)
      expect(events[0].is_free).to be true
    end

    it 'detects paid events (no ticket container = free)' do
      # sample_html has no ticket container and no free banner
      events = scraper.parse_response(sample_html)
      expect(events[0].is_free).to be true
    end

    it 'detects paid events with ticket container' do
      html = <<~HTML
        <div class="ds-listing event-card ds-event-category-live-music" data-permalink="/events/2026/11/25/paid">
          <a class="ds-listing-event-title"><span class="ds-listing-event-title-text">Paid Event</span></a>
          <div class="ds-btn-container-buy-tix">
            <a class="ds-btn ds-btn-large ds-buy-tix" href="https://cotaland.com/event">Buy</a>
          </div>
        </div>
      HTML
      events = scraper.parse_response(html)
      expect(events[0].is_free).to be false
    end
  end

  describe '#extract_sold_out' do
    it 'detects sold out events' do
      html = <<~HTML
        <div class="ds-listing event-card" data-permalink="/events/2026/11/25/soldout">
          <a class="ds-listing-event-title"><span class="ds-listing-event-title-text">Sold Out</span></a>
          <ul class="ds-listing-banners">
            <li class="ds-listing-soldout"><span>Sold Out</span></li>
          </ul>
        </div>
      HTML
      events = scraper.parse_response(html)
      expect(events[0].sold_out).to be true
    end

    it 'does not confuse free banner with sold out' do
      events = scraper.parse_response(sample_html_free)
      expect(events[0].sold_out).to be false
    end
  end

  describe '#extract_buy_url' do
    it 'extracts ticket URL from button' do
      html = <<~HTML
        <div class="ds-listing event-card" data-permalink="/events/2026/11/25/buy-test">
          <a class="ds-listing-event-title"><span class="ds-listing-event-title-text">Buy Test</span></a>
          <div class="ds-btn-container-buy-tix">
            <a class="ds-btn ds-btn-large ds-buy-tix" href="https://cotaland.com/test-event">Buy</a>
          </div>
        </div>
      HTML
      events = scraper.parse_response(html)
      expect(events[0].buy_url).to eq('https://cotaland.com/test-event')
    end

    it 'returns nil for free events without ticket container' do
      events = scraper.parse_response(sample_html_free)
      expect(events[0].buy_url).to be_nil
    end
  end

  describe '#export_jsonl' do
    it 'exports events to JSONL file' do
      events = scraper.parse_response(sample_html)
      scraper.instance_variable_set(:@events, events)
      path = '/tmp/test_do512_export.jsonl'
      File.delete(path) if File.exist?(path)

      count = scraper.export_jsonl(path)
      expect(count).to eq(1)
      expect(File.exist?(path)).to be true

      content = File.read(path)
      expect(content.lines.count).to eq(1)
      expect(JSON.parse(content.lines.first)['title']).to eq('Diles que no me maten')

      File.delete(path)
    end

    it 'creates parent directories' do
      events = scraper.parse_response(sample_html)
      scraper.instance_variable_set(:@events, events)
      path = '/tmp/test_do512_nested/dir/export.jsonl'
      File.delete(path) if File.exist?(path)
      FileUtils.rm_rf(File.dirname(path)) if File.exist?(File.dirname(path))

      count = scraper.export_jsonl(path)
      expect(count).to eq(1)
      expect(File.exist?(path)).to be true

      File.delete(path)
      FileUtils.rm_rf(File.dirname(path))
    end
  end

  describe 'fixture-based parsing' do
    let(:fixture_html) { File.read(File.expand_path('../../../fixtures/do512_page1.html', __dir__)) }
    let(:fixture_scraper) { described_class.new(rate_limit_delay: 0, pages: 2) }

    it 'accepts an already parsed Nokogiri document' do
      document = Nokogiri::HTML5.parse(fixture_html, encoding: 'UTF-8')

      expect(fixture_scraper.parse_response(document).size).to eq(3)
    end

    it 'produces only valid Event instances with required core fields' do
      events = fixture_scraper.parse_response(fixture_html)

      expect(events).not_to be_empty
      expect(events).to all(be_a(WeeklyLocalEvents::Event))
      expect(events).to all(be_valid)
      events.each do |event|
        expect(event.title.to_s.strip).not_to be_empty
        expect(event.date).to be_a(Date)
        expect(event.venue).to be_a(WeeklyLocalEvents::Venue)
        expect(event.url).to start_with('https://www.do512.com/events/')
        expect(event.source).to eq('do512')
      end
    end

    it 'exposes the complete serialized field set' do
      events = fixture_scraper.parse_response(fixture_html)
      fields = %i[
        title description date time begin_time end_time venue artists price
        price_cents currency url source image_url category is_free sold_out
        buy_url tags created_at updated_at
      ]

      events.each do |event|
        expect(event.to_hash.keys).to include(*fields)
      end
    end
  end

  describe 'anti-bot retry logic' do
    subject(:retry_scraper) { described_class.new(rate_limit_delay: 0, max_retries: 3) }

    let(:events_url) { 'https://www.do512.com/events' }
    let(:fixture_html) { File.read(File.expand_path('../../../fixtures/do512_page1.html', __dir__)) }

    it 'draws its user agent from the anti-bot pool' do
      expect(described_class::USER_AGENTS).to include(retry_scraper.user_agent)
    end

    it 'retries after HTTP 429 and parses the successful response' do
      stub_request(:get, events_url).to_return(
        { status: 429, body: 'rate limited' },
        { status: 200, body: fixture_html, headers: { 'Content-Type' => 'text/html' } }
      )

      document = retry_scraper.send(:fetch_with_retry, events_url)

      expect(document.css('.event-card').size).to eq(3)
      expect(a_request(:get, events_url)).to have_been_made.times(2)
      expect(described_class::USER_AGENTS).to include(retry_scraper.last_user_agent)
    end

    it 'retries after an HTTP 403 bot challenge' do
      stub_request(:get, events_url).to_return(
        { status: 403, body: 'forbidden' },
        { status: 200, body: fixture_html }
      )

      document = retry_scraper.send(:fetch_with_retry, events_url)

      expect(document.css('.event-card').size).to eq(3)
      expect(a_request(:get, events_url)).to have_been_made.times(2)
    end

    it 'gives up after max_retries consecutive rate-limit responses' do
      stub_request(:get, events_url).to_return(
        { status: 429, body: 'rate limited' },
        { status: 429, body: 'rate limited' },
        { status: 429, body: 'rate limited' }
      )

      expect(retry_scraper.send(:fetch_with_retry, events_url)).to be_nil
      expect(a_request(:get, events_url)).to have_been_made.times(3)
    end

    it 'does not retry an HTTP 404 response' do
      stub_request(:get, events_url).to_return(status: 404)

      expect(retry_scraper.send(:fetch_with_retry, events_url)).to be_nil
      expect(a_request(:get, events_url)).to have_been_made.once
    end

    it 'retries after a transient network error' do
      stub_request(:get, events_url)
        .to_raise(Errno::ECONNRESET)
        .then.to_return(status: 200, body: fixture_html)

      document = retry_scraper.send(:fetch_with_retry, events_url)

      expect(document.css('.event-card').size).to eq(3)
      expect(a_request(:get, events_url)).to have_been_made.times(2)
    end

    it 'sends browser-like anti-bot headers with each request' do
      stub_request(:get, events_url)
        .with(headers: { 'Accept-Language' => 'en-US,en;q=0.9' })
        .to_return(status: 200, body: fixture_html)

      retry_scraper.send(:fetch_with_retry, events_url)

      expect(a_request(:get, events_url)).to have_been_made.once
    end
  end

  describe 'pagination and JSONL output (fixture-backed)' do
    let(:events_url) { 'https://www.do512.com/events' }
    let(:page2_url) { 'https://www.do512.com/events/?page=2' }
    let(:fixture_html) { File.read(File.expand_path('../../../fixtures/do512_page1.html', __dir__)) }
    let(:fixture_scraper) { described_class.new(rate_limit_delay: 0, pages: 2) }

    it 'scrapes up to the configured page count and then stops' do
      stub_request(:get, events_url).to_return(status: 200, body: fixture_html)
      stub_request(:get, page2_url).to_return(status: 200, body: fixture_html)

      events = fixture_scraper.events

      expect(events.size).to eq(6)
      expect(fixture_scraper.pages_scraped).to eq(2)
      expect(a_request(:get, 'https://www.do512.com/events/?page=3')).not_to have_been_made
    end

    it 'stops when a page contains no event cards' do
      stub_request(:get, events_url).to_return(status: 200, body: fixture_html)
      stub_request(:get, page2_url).to_return(status: 200, body: '<html><body></body></html>')

      events = fixture_scraper.events

      expect(events.size).to eq(3)
      expect(fixture_scraper.pages_scraped).to eq(2)
    end

    it 'writes one valid JSON object per line with full field set and nested venue' do
      Dir.mktmpdir do |dir|
        path = File.join(dir, 'nested', 'dir', 'do512.jsonl')
        events = fixture_scraper.parse_response(fixture_html)
        fixture_scraper.instance_variable_set(:@events, events)

        expect(fixture_scraper.export_jsonl(path)).to eq(events.size)
        records = File.readlines(path, chomp: true).map { |line| JSON.parse(line) }

        expect(records.size).to eq(3)
        expect(records).to all(be_a(Hash))
        expect(records.first['title']).to eq('Cosmic Vibes')
        expect(records.first['venue']).to be_a(Hash)
        expect(records.first['venue']['name']).to eq('Hotel Vegas')
        expected_keys = %w[
          title description date time begin_time end_time venue artists price
          price_cents currency url source image_url category is_free sold_out
          buy_url tags created_at updated_at
        ]
        records.each { |record| expect(record.keys).to include(*expected_keys) }
      end
    end
  end
end
