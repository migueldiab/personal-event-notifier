# frozen_string_literal: true

require 'spec_helper'
require 'weekly_local_events/scrapers/eventbrite_api_scraper'

RSpec.describe WeeklyLocalEvents::Scrapers::EventbriteApiScraper do
  subject(:scraper) { described_class.new(config, scraper: inner_scraper, api_client: api_client) }

  let(:logger) { instance_double(Logger, info: nil, warn: nil, error: nil) }
  let(:config) do
    double(
      'config',
      logger: logger,
      eventbrite_sources: sources,
      eventbrite_sources_path: sources_path
    )
  end
  let(:sources) { [{ 'type' => 'venue', 'id' => '100', 'endpoint' => '/v3/venues/100/events/' }] }
  let(:sources_path) { nil }
  let(:inner_scraper) { instance_double(WeeklyLocalEvents::Scrapers::EventbriteScraper) }
  let(:api_client) { instance_double(WeeklyLocalEvents::EventbriteApiClient) }
  let(:discovered_sources) do
    [{ 'type' => 'venue', 'id' => '300', 'endpoint' => '/v3/venues/300/events/' }]
  end
  let(:discovery) do
    instance_double(WeeklyLocalEvents::EventbriteSourceDiscovery, discover: discovered_sources)
  end

  let(:raw_event) do
    {
      id: '1',
      title: 'Wine Tasting',
      start_date: '2026-12-05T17:30:00',
      end_date: '2026-12-05T20:30:00',
      venue_name: 'Central Market',
      venue_address: '4001 N Lamar Blvd, Austin, TX 78756',
      ticket_url: 'https://www.eventbrite.com/e/wine-tasting-tickets-1',
      description: 'Taste local wines',
      price: '$20.00',
      price_cents: 2000,
      currency: 'USD',
      is_free: false
    }
  end

  before do
    allow(inner_scraper).to receive(:fetch_events).and_return([raw_event])
  end

  it 'has the eventbrite_api name and inherits from BaseScraper' do
    expect(scraper.name).to eq('eventbrite_api')
    expect(scraper).to be_a(WeeklyLocalEvents::BaseScraper)
  end

  describe '#events' do
    it 'maps API hashes to WeeklyLocalEvents::Event objects' do
      events = scraper.events

      expect(events.size).to eq(1)
      event = events.first
      expect(event).to be_a(WeeklyLocalEvents::Event)
      expect(event.title).to eq('Wine Tasting')
      expect(event.date).to eq(Date.new(2026, 12, 5))
      expect(event.url).to eq('https://www.eventbrite.com/e/wine-tasting-tickets-1')
      expect(event.description).to eq('Taste local wines')
      expect(event.price).to eq('$20.00')
      expect(event.price_cents).to eq(2000)
      expect(event.currency).to eq('USD')
      expect(event.is_free).to be(false)
      expect(event.source).to eq('eventbrite_api')
      expect(event.venue).to be_a(WeeklyLocalEvents::Venue)
      expect(event.venue.name).to eq('Central Market')
      expect(event.venue.address).to eq('4001 N Lamar Blvd, Austin, TX 78756')
    end

    it 'passes the configured date range as a Range<Date>' do
      scraper.events

      expect(inner_scraper).to have_received(:fetch_events) do |args|
        range = args[:date_range]
        expect(range).to be_a(Range)
        expect(range.begin).to be_a(Date)
        expect(range.end).to be_a(Date)
        expect(args[:sources]).to eq(sources)
      end
    end

    it 'skips malformed entries missing required fields' do
      allow(inner_scraper).to receive(:fetch_events).and_return(
        [
          raw_event,
          { id: '2', title: nil, start_date: '2026-12-05T17:30:00', ticket_url: 'https://x.test/2', venue_name: 'X' },
          { id: '3', title: 'No venue', start_date: '2026-12-05T17:30:00', ticket_url: 'https://x.test/3' },
          { id: '4', title: 'No url', start_date: '2026-12-05T17:30:00', venue_name: 'X' },
          { id: '5', title: 'No date', ticket_url: 'https://x.test/5', venue_name: 'X' },
          'not a hash',
        ]
      )

      events = scraper.events
      expect(events.map(&:title)).to eq(['Wine Tasting'])
    end

    it 'discovers venue sources when none are explicitly configured' do
      allow(config).to receive_messages(eventbrite_sources: nil, eventbrite_sources_path: nil)
      discovered = described_class.new(config, scraper: inner_scraper, discovery: discovery)

      discovered.events

      expect(inner_scraper).to have_received(:fetch_events)
        .with(hash_including(sources: discovered_sources))
      expect(logger).to have_received(:info).with(/discovered 1 Eventbrite venue sources/)
    end

    it 'returns [] and warns when discovery finds no venues' do
      allow(config).to receive_messages(eventbrite_sources: nil, eventbrite_sources_path: nil)
      allow(discovery).to receive(:discover).and_return([])
      no_sources = described_class.new(config, scraper: inner_scraper, discovery: discovery)

      expect(no_sources.events).to eq([])
      expect(inner_scraper).not_to have_received(:fetch_events)
      expect(logger).to have_received(:warn).with(/eventbrite_api skipped: no Eventbrite venue sources/)
    end

    it 'prefers explicit sources over discovery' do
      explicit = described_class.new(config, scraper: inner_scraper, discovery: discovery)

      explicit.events

      expect(discovery).not_to have_received(:discover)
    end

    it 'accepts a configured sources path when source array is absent' do
      allow(config).to receive_messages(eventbrite_sources: nil, eventbrite_sources_path: '/tmp/sources.json')
      from_path = described_class.new(config, scraper: inner_scraper)

      from_path.events

      expect(inner_scraper).to have_received(:fetch_events).with(hash_including(sources: '/tmp/sources.json'))
    end

    it 'returns [] and warns when credentials are missing and no injected scraper is given' do
      allow(config).to receive_messages(eventbrite_sources: sources, eventbrite_sources_path: nil)
      unauthenticated = described_class.new(config, api_client: nil)
      allow(WeeklyLocalEvents::EventbriteClient).to receive(:from_env)
        .and_return(instance_double(WeeklyLocalEvents::EventbriteClient, configured?: false))

      expect(unauthenticated.events).to eq([])
      expect(logger).to have_received(:warn).with(/missing Eventbrite credentials/)
    end

    it 'rescues TokenExpired into [] with a warning' do
      allow(inner_scraper).to receive(:fetch_events)
        .and_raise(WeeklyLocalEvents::Scrapers::EventbriteScraper::TokenExpired, 'expired')

      expect(scraper.events).to eq([])
      expect(logger).to have_received(:warn).with(/TokenExpired/)
    end

    it 'rescues API errors into [] with a warning' do
      allow(inner_scraper).to receive(:fetch_events)
        .and_raise(WeeklyLocalEvents::EventbriteApiClient::RequestError, '500')

      expect(scraper.events).to eq([])
      expect(logger).to have_received(:warn).with(/RequestError/)
    end

    it 'rescues NoVenuesFound into [] with a warning' do
      allow(inner_scraper).to receive(:fetch_events)
        .and_raise(WeeklyLocalEvents::Scrapers::EventbriteScraper::NoVenuesFound, 'none')

      expect(scraper.events).to eq([])
      expect(logger).to have_received(:warn).with(/NoVenuesFound/)
    end

    it 'treats zero-cent events as free when price string is missing' do
      allow(inner_scraper).to receive(:fetch_events).and_return(
        [raw_event.merge(price: nil, price_cents: 0, is_free: true)]
      )

      event = scraper.events.first
      expect(event.price).to eq('Free')
      expect(event.price_cents).to eq(0)
      expect(event.is_free).to be(true)
    end
  end
end
