# frozen_string_literal: true

require 'spec_helper'
require 'webmock/rspec'
require 'weekly_local_events/scrapers/community_impact_scraper'

RSpec.describe WeeklyLocalEvents::Scrapers::CommunityImpactScraper do
  subject(:scraper) { described_class.new(config) }

  let(:fixture_html) { File.read(File.expand_path('../../../fixtures/community_impact_calendar.html', __dir__)) }
  let(:config) { WeeklyLocalEvents::Config.defaults_only }
  let(:date_range) { WeeklyLocalEvents::DateRange.from_days(3) }
  let(:config_with_range) do
    { name: 'community_impact', base_url: 'https://communityimpact.com',
      date_range: date_range, user_agent: 'TestBot/1.0',
      rate_limit_delay: 0, max_retries: 2, backoff_base: 0.01, jitter: 0 }
  end
  let(:scraper_with_range) { described_class.new(config_with_range) }

  let(:sample_json_ld) do
    <<~JSON
      {
        "@type": "CollectionPage",
        "@id": "https://communityimpact.com/austin/calendar/",
        "url": "https://communityimpact.com/austin/calendar/",
        "name": "Austin Events",
        "description": "Local events happening across Austin.",
        "inLanguage": "en-US",
        "mainEntity": {
          "@type": "ItemList",
          "itemListOrder": "https://schema.org/ItemListOrderAscending",
          "numberOfItems": 3,
          "itemListElement": [
            {
              "@type": "ListItem",
              "position": 1,
              "url": "https://communityimpact.com/austin/calendar/meet-megan-jaster-austin-artist-of-the-month/",
              "item": {
                "@type": "Event",
                "name": "Meet Megan Jaster · Austin Artist of the Month",
                "startDate": "2026-12-01T19:00:00.000Z",
                "endDate": "2026-12-01T21:00:00.000Z",
                "eventStatus": "https://schema.org/EventScheduled",
                "description": "Austin painter Megan Jaster is November's Austin Artist of the Month at Unchained.Art Contemporary Gallery.",
                "location": {
                  "@type": "Place",
                  "name": "Unchained.Art Contemporary Gallery",
                  "address": "311 West 7th Street, Suite 307, Austin, TX 78701"
                },
                "keywords": "Arts"
              }
            },
            {
              "@type": "ListItem",
              "position": 2,
              "url": "https://communityimpact.com/austin/calendar/live-jazz-night/",
              "item": {
                "@type": "Event",
                "name": "Live Jazz Night",
                "startDate": "2026-12-02T20:00:00.000Z",
                "endDate": "2026-12-02T23:00:00.000Z",
                "description": "An evening of live jazz featuring local artists.",
                "location": {
                  "@type": "Place",
                  "name": "The Continental Club",
                  "address": "1315 S Congress Ave, Austin, TX 78704"
                },
                "offers": {
                  "@type": "Offer",
                  "price": "15.00",
                  "priceCurrency": "USD"
                },
                "keywords": "Music"
              }
            },
            {
              "@type": "ListItem",
              "position": 3,
              "url": "https://communityimpact.com/austin/calendar/free-open-mic/",
              "item": {
                "@type": "Event",
                "name": "Free Open Mic Night",
                "startDate": "2026-12-03T19:00:00.000Z",
                "endDate": "2026-12-03T22:00:00.000Z",
                "description": "Open mic night for local performers.",
                "location": {
                  "@type": "Place",
                  "name": "Bathtub Row",
                  "address": "1417 S Congress Ave, Austin, TX 78704"
                },
                "offers": {
                  "@type": "Offer",
                  "price": "0",
                  "priceCurrency": "USD"
                },
                "keywords": "Music"
              }
            }
          ]
        }
      }
    JSON
  end

  let(:sample_json_ld_multi_day) do
    <<~JSON
      {
        "@type": "CollectionPage",
        "mainEntity": {
          "@type": "ItemList",
          "itemListElement": [
            {
              "@type": "ListItem",
              "position": 1,
              "url": "https://communityimpact.com/austin/calendar/holiday-lights/",
              "item": {
                "@type": "Event",
                "name": "Holiday Lights Festival",
                "startDate": "2026-12-10T00:00:00.000Z",
                "endDate": "2026-12-24T23:59:59.999Z",
                "description": "A month-long holiday lights display.",
                "location": {
                  "@type": "Place",
                  "name": "Zilker Park",
                  "address": "2100 Barton Springs Rd, Austin, TX 78746"
                }
              }
            }
          ]
        }
      }
    JSON
  end

  let(:sample_json_ld_no_venue) do
    <<~JSON
      {
        "@type": "CollectionPage",
        "mainEntity": {
          "@type": "ItemList",
          "itemListElement": [
            {
              "@type": "ListItem",
              "position": 1,
              "url": "https://communityimpact.com/austin/calendar/virtual-event/",
              "item": {
                "@type": "Event",
                "name": "Virtual Workshop",
                "startDate": "2026-12-05T14:00:00.000Z",
                "endDate": "2026-12-05T16:00:00.000Z",
                "description": "An online workshop."
              }
            }
          ]
        }
      }
    JSON
  end

  describe '#initialize' do
    it 'sets the name to community_impact' do
      expect(scraper.name).to eq('community_impact')
    end

    it 'sets the base_url to the Community Impact URL' do
      expect(scraper.base_url).to eq('https://communityimpact.com')
    end

    it 'sets a proper user agent' do
      expect(scraper.user_agent).to include('WeeklyLocalEvents')
    end

    it 'inherits from BaseScraper' do
      expect(scraper).to be_a(WeeklyLocalEvents::BaseScraper)
    end
  end

  describe '#parse_response' do
    it 'parses events from JSON-LD structured data' do
      html = "<html><head><script type=\"application/ld+json\">#{sample_json_ld}</script></head><body></body></html>"
      events = scraper.parse_response(html)
      expect(events).to be_an(Array)
      expect(events.size).to eq(3)
    end

    it 'extracts title from events' do
      html = "<html><head><script type=\"application/ld+json\">#{sample_json_ld}</script></head><body></body></html>"
      events = scraper.parse_response(html)
      expect(events[0].title).to eq('Meet Megan Jaster · Austin Artist of the Month')
      expect(events[1].title).to eq('Live Jazz Night')
      expect(events[2].title).to eq('Free Open Mic Night')
    end

    it 'extracts date from events' do
      html = "<html><head><script type=\"application/ld+json\">#{sample_json_ld}</script></head><body></body></html>"
      events = scraper.parse_response(html)
      expect(events[0].date).to eq(Date.new(2026, 12, 1))
      expect(events[1].date).to eq(Date.new(2026, 12, 2))
      expect(events[2].date).to eq(Date.new(2026, 12, 3))
    end

    it 'extracts time from events (converting UTC to CST)' do
      html = "<html><head><script type=\"application/ld+json\">#{sample_json_ld}</script></head><body></body></html>"
      events = scraper.parse_response(html)
      # 19:00 UTC = 13:00 CST
      expect(events[0].time).to eq('13:00')
      # 20:00 UTC = 14:00 CST
      expect(events[1].time).to eq('14:00')
    end

    it 'extracts venue from events' do
      html = "<html><head><script type=\"application/ld+json\">#{sample_json_ld}</script></head><body></body></html>"
      events = scraper.parse_response(html)
      expect(events[0].venue.name).to eq('Unchained.Art Contemporary Gallery')
      expect(events[0].venue.city).to eq('Austin')
      expect(events[0].venue.state).to eq('TX')
      expect(events[0].venue.zip).to eq('78701')
    end

    it 'extracts price from events' do
      html = "<html><head><script type=\"application/ld+json\">#{sample_json_ld}</script></head><body></body></html>"
      events = scraper.parse_response(html)
      expect(events[0].price).to eq('')
      expect(events[1].price).to eq('$15.00 USD')
      expect(events[1].price_cents).to eq(1500)
      expect(events[2].price).to eq('$0 USD')
      expect(events[2].price_cents).to eq(0)
    end

    it 'extracts URL from events' do
      html = "<html><head><script type=\"application/ld+json\">#{sample_json_ld}</script></head><body></body></html>"
      events = scraper.parse_response(html)
      expect(events[0].url).to eq('https://communityimpact.com/austin/calendar/meet-megan-jaster-austin-artist-of-the-month/')
      expect(events[1].url).to eq('https://communityimpact.com/austin/calendar/live-jazz-night/')
    end

    it 'extracts description from events' do
      html = "<html><head><script type=\"application/ld+json\">#{sample_json_ld}</script></head><body></body></html>"
      events = scraper.parse_response(html)
      expect(events[0].description).to eq("Austin painter Megan Jaster is November's Austin Artist of the Month at Unchained.Art Contemporary Gallery.")
    end

    it 'sets source to community_impact' do
      html = "<html><head><script type=\"application/ld+json\">#{sample_json_ld}</script></head><body></body></html>"
      events = scraper.parse_response(html)
      expect(events[0].source).to eq('community_impact')
    end

    it 'handles multi-day events (uses start date)' do
      html = "<html><head><script type=\"application/ld+json\">#{sample_json_ld_multi_day}</script></head><body></body></html>"
      events = scraper.parse_response(html)
      expect(events.size).to eq(1)
      expect(events[0].title).to eq('Holiday Lights Festival')
      expect(events[0].date).to eq(Date.new(2026, 12, 10))
    end

    it 'handles events without a venue' do
      html = "<html><head><script type=\"application/ld+json\">#{sample_json_ld_no_venue}</script></head><body></body></html>"
      events = scraper.parse_response(html)
      expect(events.size).to eq(1)
      expect(events[0].title).to eq('Virtual Workshop')
      expect(events[0].venue).to be_nil
    end

    it 'handles missing time gracefully' do
      html_no_time = <<~HTML
        <html><head><script type="application/ld+json">
        {
          "@type": "CollectionPage",
          "mainEntity": {
            "@type": "ItemList",
            "itemListElement": [
              {
                "@type": "ListItem",
                "item": {
                  "@type": "Event",
                  "name": "No Time Event",
                  "startDate": "2026-12-05"
                }
              }
            ]
          }
        }
        </script></head><body></body></html>
      HTML
      events = scraper.parse_response(html_no_time)
      expect(events.size).to eq(1)
      expect(events[0].title).to eq('No Time Event')
      # Event normalizes nil time to "" (ActiveModel behavior)
      expect(events[0].time).to eq('')
    end

    it 'returns empty array for empty HTML' do
      events = scraper.parse_response('<html><body></body></html>')
      expect(events).to be_empty
    end

    it 'returns empty array for nil input' do
      events = scraper.parse_response(nil)
      expect(events).to be_empty
    end

    it 'returns empty array for invalid JSON-LD' do
      html = '<html><head><script type="application/ld+json">{invalid json</script></head><body></body></html>'
      events = scraper.parse_response(html)
      expect(events).to be_empty
    end

    it 'skips events without a name' do
      html = <<~HTML
        <html><head><script type="application/ld+json">
        {
          "@type": "CollectionPage",
          "mainEntity": {
            "@type": "ItemList",
            "itemListElement": [
              {
                "@type": "ListItem",
                "item": {
                  "@type": "Event",
                  "name": ""
                }
              }
            ]
          }
        }
        </script></head><body></body></html>
      HTML
      events = scraper.parse_response(html)
      expect(events).to be_empty
    end
  end

  describe '#events' do
    it 'returns an array of Event objects' do
      stub_request(:get, %r{https://communityimpact.com/austin/calendar/\?from=\d{4}-\d{2}-\d{2}&to=\d{4}-\d{2}-\d{2}(&page=\d+)?})
        .to_return(status: 200, body: "<html><head><script type=\"application/ld+json\">#{sample_json_ld}</script></head><body></body></html>", headers: { 'Content-Type' => 'text/html' })

      events = scraper_with_range.events
      expect(events).to be_an(Array)
      expect(events).to all(be_a(WeeklyLocalEvents::Event))
    end

    it 'handles network failures gracefully' do
      stub_request(:get, %r{https://communityimpact.com/austin/calendar/\?from=\d{4}-\d{2}-\d{2}&to=\d{4}-\d{2}-\d{2}(&page=\d+)?})
        .to_raise(Errno::ECONNREFUSED)
      stub_request(:get, %r{https://(satxevents|dfwevents)\.communityimpact\.com/calendar/})
        .to_return(status: 404)

      events = scraper_with_range.events
      expect(events).to be_an(Array)
      expect(events).to be_empty
    end

    it 'handles HTTP 404 gracefully' do
      stub_request(:get, %r{https://communityimpact.com/austin/calendar/\?from=\d{4}-\d{2}-\d{2}&to=\d{4}-\d{2}-\d{2}(&page=\d+)?})
        .to_return(status: 404)
      stub_request(:get, %r{https://(satxevents|dfwevents)\.communityimpact\.com/calendar/})
        .to_return(status: 404)

      events = scraper_with_range.events
      expect(events).to be_an(Array)
      expect(events).to be_empty
    end

    it 'handles HTTP 429 (rate limit) gracefully' do
      stub_request(:get, %r{https://communityimpact.com/austin/calendar/\?from=\d{4}-\d{2}-\d{2}&to=\d{4}-\d{2}-\d{2}(&page=\d+)?})
        .to_return(status: 429)
      stub_request(:get, %r{https://(satxevents|dfwevents)\.communityimpact\.com/calendar/})
        .to_return(status: 429)

      events = scraper_with_range.events
      expect(events).to be_an(Array)
      expect(events).to be_empty
    end

    it 'handles pagination across multiple pages' do
      stub_request(:get, %r{https://communityimpact.com/austin/calendar/\?from=\d{4}-\d{2}-\d{2}&to=\d{4}-\d{2}-\d{2}(&page=\d+)?})
        .to_return(status: 200, body: "<html><head><script type=\"application/ld+json\">#{sample_json_ld}</script></head><body></body></html>", headers: { 'Content-Type' => 'text/html' })

      events = scraper_with_range.events
      expect(events).to be_an(Array)
      expect(events).to all(be_a(WeeklyLocalEvents::Event))
    end
  end

  describe '#build_calendar_url' do
    it 'builds correct URL for a given date' do
      date = Date.new(2026, 12, 1)
      url = scraper.send(:build_calendar_url, date, 1)
      expect(url).to eq('https://communityimpact.com/austin/calendar/?from=2026-12-01&to=2026-12-01')
    end

    it 'adds page parameter for pagination' do
      date = Date.new(2026, 12, 1)
      url = scraper.send(:build_calendar_url, date, 3)
      expect(url).to eq('https://communityimpact.com/austin/calendar/?from=2026-12-01&to=2026-12-01&page=3')
    end
  end

  describe '#parse_iso_date' do
    it 'parses ISO 8601 date string' do
      date = scraper.send(:parse_iso_date, '2026-12-01T19:00:00.000Z')
      expect(date).to eq(Date.new(2026, 12, 1))
    end

    it 'handles nil input' do
      expect(scraper.send(:parse_iso_date, nil)).to be_nil
    end

    it 'handles empty string input' do
      expect(scraper.send(:parse_iso_date, '')).to be_nil
    end

    it 'handles invalid date string' do
      expect(scraper.send(:parse_iso_date, 'not-a-date')).to be_nil
    end
  end

  describe '#extract_time_from_date_range' do
    it 'extracts time from ISO date string' do
      event_data = { 'startDate' => '2026-12-01T19:00:00.000Z' }
      time = scraper.send(:extract_time_from_date_range, event_data)
      expect(time).to eq('13:00')
    end

    it 'handles nil startDate' do
      event_data = {}
      expect(scraper.send(:extract_time_from_date_range, event_data)).to be_nil
    end

    it 'converts midnight UTC to 6 PM CST previous day' do
      event_data = { 'startDate' => '2026-12-01T00:00:00.000Z' }
      time = scraper.send(:extract_time_from_date_range, event_data)
      expect(time).to eq('18:00')
    end

    it 'handles noon UTC' do
      event_data = { 'startDate' => '2026-12-01T12:00:00.000Z' }
      time = scraper.send(:extract_time_from_date_range, event_data)
      expect(time).to eq('06:00')
    end
  end

  describe '#parse_address' do
    it 'parses full address with city, state, zip' do
      result = scraper.send(:parse_address, '311 West 7th Street, Suite 307, Austin, TX 78701')
      expect(result[:address]).to eq('311 West 7th Street, Suite 307')
      expect(result[:city]).to eq('Austin')
      expect(result[:state]).to eq('TX')
      expect(result[:zip]).to eq('78701')
    end

    it 'handles address without city/state/zip' do
      result = scraper.send(:parse_address, '123 Main Street')
      expect(result[:address]).to eq('123 Main Street')
      expect(result[:city]).to be_empty
    end

    it 'handles nil input' do
      result = scraper.send(:parse_address, nil)
      expect(result[:address]).to be_empty
    end
  end

  describe '#extract_price' do
    it 'extracts price from offers' do
      event_data = { 'offers' => { 'price' => '25.00', 'priceCurrency' => 'USD' } }
      price = scraper.send(:extract_price, event_data)
      expect(price).to eq('$25.00 USD')
    end

    it 'handles missing offers' do
      event_data = {}
      expect(scraper.send(:extract_price, event_data)).to be_nil
    end

    it 'handles nil price' do
      event_data = { 'offers' => {} }
      expect(scraper.send(:extract_price, event_data)).to be_nil
    end
  end

  describe '#resolve_event_url' do
    it 'returns absolute URLs as-is' do
      url = scraper.send(:resolve_event_url, 'https://communityimpact.com/austin/calendar/test/')
      expect(url).to eq('https://communityimpact.com/austin/calendar/test/')
    end

    it 'makes relative URLs absolute' do
      url = scraper.send(:resolve_event_url, '/austin/calendar/test/')
      expect(url).to eq('https://communityimpact.com/austin/calendar/test/')
    end

    it 'handles nil input' do
      expect(scraper.send(:resolve_event_url, nil)).to be_nil
    end

    it 'handles empty string' do
      expect(scraper.send(:resolve_event_url, '')).to be_nil
    end
  end

  describe 'anti-bot resilience' do
    it 'builds an anti-bot fetcher limited to about five requests per minute' do
      expect(scraper.anti_bot_fetcher).to be_a(WeeklyLocalEvents::AntiBotFetcher)
      expect(scraper.rate_limit_delay).to eq(12.0)
    end

    it 'includes satxevents and dfwevents in the regional fallback chain' do
      variants = scraper.send(:regional_variant_urls, 'https://communityimpact.com/austin/calendar/?from=2026-12-01')

      expect(variants).to include(a_string_including('satxevents.communityimpact.com'))
      expect(variants).to include(a_string_including('dfwevents.communityimpact.com'))
    end

    it 'fetches events from the primary calendar' do
      stub_request(:get, %r{https://communityimpact\.com/austin/calendar/\?from=\d{4}-\d{2}-\d{2}})
        .to_return(status: 200,
                   body: "<html><head><script type=\"application/ld+json\">#{sample_json_ld}</script></head></html>",
                   headers: { 'Content-Type' => 'text/html' })

      expect(scraper_with_range.events.map(&:title)).to include('Live Jazz Night')
    end

    it 'falls back to a regional variant after repeated 429 responses' do
      primary = %r{https://communityimpact\.com/austin/calendar/\?from=\d{4}-\d{2}-\d{2}}
      regional = %r{https://satxevents\.communityimpact\.com/calendar/\?from=\d{4}-\d{2}-\d{2}}
      stub_request(:get, primary).to_return(status: 429, body: '')
      stub_request(:get, regional)
        .to_return(status: 200,
                   body: "<html><head><script type=\"application/ld+json\">#{sample_json_ld}</script></head></html>",
                   headers: { 'Content-Type' => 'text/html' })

      events = scraper_with_range.events

      expect(events.size).to eq(3)
      expect(events.map(&:title)).to include('Live Jazz Night')
    end

    it 'returns no events and does not raise on a bot-challenge page' do
      stub_request(:get, %r{https://(communityimpact\.com/austin|satxevents\.communityimpact\.com|dfwevents\.communityimpact\.com)/calendar/})
        .to_return(status: 200, body: '<html><title>Just a moment...</title></html>')

      expect { scraper_with_range.events }.not_to raise_error
      expect(scraper_with_range.events).to be_empty
    end

    it 'skips premium content that redirects to the login wall' do
      stub_request(:get, %r{https://communityimpact\.com/austin/calendar/})
        .to_return(status: 302, headers: { 'Location' => 'https://communityimpact.com/premium-signin' })

      expect { scraper_with_range.events }.not_to raise_error
      expect(scraper_with_range.events).to be_empty
    end

    it 'returns no events and does not raise on HTTP 403' do
      stub_request(:get, %r{https://(communityimpact\.com/austin|satxevents\.communityimpact\.com|dfwevents\.communityimpact\.com)/calendar/})
        .to_return(status: 403, body: '<html>Access Denied</html>')

      expect { scraper_with_range.events }.not_to raise_error
      expect(scraper_with_range.events).to be_empty
    end

    it 'uses the configured cached fixture when the live page is a 403' do
      logger = instance_double(Logger, info: nil, warn: nil, error: nil)
      cfg = config_with_range.merge(
        date_range: WeeklyLocalEvents::DateRange.new(start: Date.today, end_date: Date.today),
        fixture_path: File.expand_path('../../../fixtures/cached_calendar_with_events.html', __dir__),
        logger: logger
      )
      blocked_scraper = described_class.new(cfg)
      stub_request(:get, %r{https://(communityimpact\.com/austin|satxevents\.communityimpact\.com|dfwevents\.communityimpact\.com)/calendar/})
        .to_return(status: 403, body: '<html>Attention Required! | Cloudflare</html>')

      events = blocked_scraper.events

      expect(events.map(&:title)).to include('Cached Holiday Market')
      expect(logger).to have_received(:warn).with(/cached fixture/i)
    end
  end

  describe 'HTML fixture parsing' do
    let(:events) { scraper.parse_response(fixture_html) }

    it 'extracts every JSON-LD event from the sample page' do
      expect(events.size).to eq(3)
      expect(events.map(&:title)).to eq(
        [
          'Meet Megan Jaster · Austin Artist of the Month',
          'Holiday Lights Festival',
          'Free Open Mic Night',
        ]
      )
    end

    it 'populates the required fields for every extracted event' do
      events.each do |event|
        expect(event.title).not_to be_empty
        expect(event.date).to be_a(Date)
        expect(event.time).to be_a(String)
        expect(event.url).to start_with('https://communityimpact.com/')
        expect(event.source).to eq('community_impact')
      end
    end

    it 'reads date, time, venue and description from the ListItem' do
      first = events.first

      expect(first.date).to eq(Date.new(2026, 11, 26))
      expect(first.time).to eq('12:00')
      expect(first.venue.name).to eq('Unchained.Art Contemporary Gallery')
      expect(first.venue.city).to eq('Austin')
      expect(first.venue.state).to eq('TX')
      expect(first.description).to start_with('Austin painter Megan Jaster')
    end

    it 'normalizes an explicit schema.org offer into a price' do
      expect(events.last.price).to eq('$0 USD')
      expect(events.last.price_cents).to eq(0)
    end

    it 'accepts an already parsed Nokogiri document' do
      document = Nokogiri::HTML5.parse(fixture_html, encoding: 'UTF-8')

      expect(scraper.parse_response(document).size).to eq(3)
    end

    it 'skips unrelated and malformed JSON-LD blocks without raising' do
      expect(fixture_html).to include('{"@type":"WebSite"}')

      expect { events }.not_to raise_error
      expect(events.size).to eq(3)
    end
  end

  describe "'Multiple showtimes' recurring events" do
    let(:events) { scraper.parse_response(fixture_html) }
    let(:recurring) { events.find { |event| event.title == 'Holiday Lights Festival' } }

    it 'keeps the literal card label out of the parsed event fields' do
      expect(fixture_html).to include('Multiple showtimes')

      expect(recurring.title).to eq('Holiday Lights Festival')
      expect(recurring.time).not_to eq('Multiple showtimes')
    end

    it 'uses the JSON-LD start date and does not expand unavailable showtimes' do
      expect(events.size).to eq(3)
      expect(recurring.date).to eq(Date.new(2026, 11, 26))
      expect(recurring.time).to eq('18:00')
    end

    it 'retains the multi-day run description and venue' do
      expect(recurring.description).to include('multiple showtimes')
      expect(recurring.venue.name).to eq('Zilker Park')
    end

    it 'handles a recurring event whose JSON-LD has a date but no start time' do
      html = <<~HTML
        <html><head><script type="application/ld+json">
        {"@type":"CollectionPage","mainEntity":{"@type":"ItemList","itemListElement":[
          {"@type":"ListItem","url":"https://communityimpact.com/austin/calendar/all-day/",
           "item":{"@type":"Event","name":"All Day Recurrence","startDate":"2026-11-26","endDate":"2026-11-28"}}
        ]}}</script></head><body><span>Multiple showtimes</span></body></html>
      HTML

      parsed = scraper.parse_response(html)

      expect(parsed.size).to eq(1)
      expect(parsed.first.date).to eq(Date.new(2026, 11, 26))
      expect(parsed.first.time).to eq('')
    end
  end

  describe 'rate limiting with stubbed HTTP' do
    it 'consults the limiter before the HTTP request' do
      limiter = instance_double(WeeklyLocalEvents::RateLimiter, wait: nil)
      local_config = { date_range_days: 0, rate_limit_delay: 0, max_retries: 1, backoff_base: 0, jitter: 0, rate_limiter: limiter }
      limited = described_class.new(local_config)
      primary_pattern = %r{https://communityimpact\.com/austin/calendar/\?from=\d{4}-\d{2}-\d{2}}
      regional_pattern = %r{https://(satxevents|dfwevents)\.communityimpact\.com/calendar/\?from=\d{4}-\d{2}-\d{2}}
      stub_request(:get, primary_pattern).to_return(status: 200, body: fixture_html, headers: { 'Content-Type' => 'text/html' })
      stub_request(:get, regional_pattern).to_return(status: 503)

      events = limited.events

      expect(events.size).to eq(3)
      expect(limiter).to have_received(:wait).once
    end

    it 'paces consecutive requests with an injected clock instead of sleeping in real time' do
      now = [0.0]
      slept = []
      limiter = WeeklyLocalEvents::RateLimiter.new(
        requests_per_minute: 60,
        jitter: 0,
        clock: -> { now[0] },
        sleeper: lambda { |seconds|
          slept << seconds
          now[0] += seconds
        }
      )
      local_config = { date_range_days: 0, rate_limit_delay: 0, max_retries: 1, backoff_base: 0, jitter: 0, rate_limiter: limiter }
      limited = described_class.new(local_config)
      primary_pattern = %r{https://communityimpact\.com/austin/calendar/\?from=\d{4}-\d{2}-\d{2}}
      regional_pattern = %r{https://(satxevents|dfwevents)\.communityimpact\.com/calendar/\?from=\d{4}-\d{2}-\d{2}}
      stub_request(:get, primary_pattern).to_return(status: 200, body: fixture_html, headers: { 'Content-Type' => 'text/html' })
      stub_request(:get, regional_pattern).to_return(status: 503)
      today = Date.today
      primary_url = "https://communityimpact.com/austin/calendar/?from=#{today}&to=#{today}"

      limited.scrape_page(primary_url)
      limited.scrape_page(primary_url)

      expect(slept.length).to eq(1)
      expect(slept.first).to be_within(0.001).of(1.0)
      expect(a_request(:get, primary_pattern)).to have_been_made.twice
    end
  end

  describe 'fallback chain (primary → regional → headless)' do
    let(:headless) { instance_double(WeeklyLocalEvents::HeadlessBrowserFetcher, call: fixture_html) }
    let(:chain_config) { { date_range_days: 0, rate_limit_delay: 0, max_retries: 1, backoff_base: 0, jitter: 0, headless_fetcher: headless } }
    let(:chain_scraper) { described_class.new(chain_config) }
    let(:primary_pattern) { %r{https://communityimpact\.com/austin/calendar/\?from=\d{4}-\d{2}-\d{2}} }
    let(:satx_pattern) { %r{https://satxevents\.communityimpact\.com/calendar/\?from=\d{4}-\d{2}-\d{2}} }
    let(:dfw_pattern) { %r{https://dfwevents\.communityimpact\.com/calendar/\?from=\d{4}-\d{2}-\d{2}} }
    let(:regional_pattern) { %r{https://(satxevents|dfwevents)\.communityimpact\.com/calendar/\?from=\d{4}-\d{2}-\d{2}} }

    before do
      stub_request(:get, primary_pattern).to_return(status: 429)
      stub_request(:get, regional_pattern).to_return(status: 429)
    end

    it 'tries the primary, both regional variants, then the headless browser in order' do
      events = chain_scraper.events
      today = Date.today
      primary_url = "https://communityimpact.com/austin/calendar/?from=#{today}&to=#{today}"

      expect(events.map(&:title)).to include('Meet Megan Jaster · Austin Artist of the Month')
      expect(a_request(:get, primary_pattern)).to have_been_made.once
      expect(a_request(:get, satx_pattern)).to have_been_made.once
      expect(a_request(:get, dfw_pattern)).to have_been_made.once
      expect(headless).to have_received(:call).with(
        primary_url,
        headers: WeeklyLocalEvents::HeadlessBrowserFetcher::STEALTH_HEADERS
      )
    end

    it 'stops at the first regional variant that returns HTML' do
      stub_request(:get, satx_pattern).to_return(status: 200, body: fixture_html, headers: { 'Content-Type' => 'text/html' })

      events = chain_scraper.events

      expect(events.size).to eq(3)
      expect(a_request(:get, dfw_pattern)).not_to have_been_made
      expect(headless).not_to have_received(:call)
    end

    it 'returns no events without raising when every route fails' do
      allow(headless).to receive(:call).and_return(nil)

      expect { chain_scraper.events }.not_to raise_error
      expect(chain_scraper.events).to be_empty
    end

    it 'stops the chain at a login wall without invoking headless' do
      stub_request(:get, primary_pattern)
        .to_return(status: 302, headers: { 'Location' => 'https://communityimpact.com/premium-signin' })

      expect(chain_scraper.events).to be_empty
      expect(a_request(:get, satx_pattern)).not_to have_been_made
      expect(headless).not_to have_received(:call)
    end
  end
end
