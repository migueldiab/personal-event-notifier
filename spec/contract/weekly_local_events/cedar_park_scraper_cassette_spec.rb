# frozen_string_literal: true

require 'spec_helper'
require 'yaml'
require 'weekly_local_events/scrapers/cedar_park_scraper'

# Contract replay of the recorded live Cedar Park RSS feed. The stubbed-HTTP
# examples for this scraper live in
# spec/integration/weekly_local_events/scrapers/cedar_park_scraper_spec.rb.
RSpec.describe WeeklyLocalEvents::Scrapers::CedarParkScraper do
  let(:config) { WeeklyLocalEvents::Config.defaults_only }
  let(:scraper) { described_class.new(config) }
  let(:cassette_name) { 'cedar_park_calendar_rss' }
  let(:cassette_path) { vcr_cassette_path("#{cassette_name}.yml") }

  # The cassette was recorded from the live public CivicEngage feed and replays
  # with record: :none; WebMock blocks every unrecorded request in spec_helper.
  def replay_events
    VCR.use_cassette(cassette_name, record: :none, match_requests_on: %i[method uri]) do
      scraper.events
    end
  end

  describe '#events from the recorded live feed' do
    let(:events) { replay_events }

    it 'parses all 15 items into Events from the cedar_park source' do
      expect(events.length).to eq(15)
      expect(events).to all(be_a(WeeklyLocalEvents::Event))
      expect(events.map(&:source).uniq).to eq(['cedar_park'])
      expect(events.map(&:url)).to all(
        start_with('https://www.cedarparktexas.gov/Calendar.aspx?EID=')
      )
    end

    it 'gives every item a usable venue and an EID-based dedupe key' do
      expect(events).to all(satisfy { |event| event.venue.state == 'TX' && event.venue.zip == '78613' })
      expect(events).to all(satisfy { |event| !event.venue.name.to_s.strip.empty? })
      expect(events).to all(satisfy { |event| !event.venue.address.to_s.strip.empty? })
      expect(events.any? { |event| event.venue.name == 'Cedar Park Parks & Recreation' }).to be(true)
      expect(events.any? { |event| event.venue.address.include?('450 Cypress Creek Road') }).to be(true)
      expect(events.map { |event| scraper.dedupe_key(event) }.uniq.length).to eq(events.length)
      expect(events.map(&:tags).flatten).to all(match(/\A(?:eid:\d+|cancelled)\z/))
    end

    context 'with EID=4323' do
      let(:event) { events.find { |candidate| candidate.url.include?('EID=4323') } }

      it 'uses EventDates/EventTimes rather than pubDate' do
        expect(event.title).to eq('Courts and Track Closed for Resurfacing')
        expect(event.date).to eq(Date.new(2026, 11, 23))
        expect(event.date).not_to eq(Date.new(2026, 11, 2)) # pubDate is 2026-11-02
        expect(event.time).to eq('00:00')
        expect(event.begin_time).to eq('00:00')
        expect(event.end_time).to eq('23:59')
      end

      it 'carries the default venue address, EID tag and no price' do
        expect(event.venue.name).to eq('Cedar Park Parks & Recreation')
        expect(event.venue.address).to eq('1435 Main Street')
        expect(event.venue.city).to eq('Cedar Park')
        expect(event.venue.state).to eq('TX')
        expect(event.venue.zip).to eq('78613')
        expect(event.tags).to include('eid:4323')
        expect(scraper.dedupe_key(event)).to eq('cedar_park:4323')
        expect(event.price.to_s.strip).to be_empty
        expect(event.price_cents).to be_nil
      end

      it 'resolves the wall-clock start in America/Chicago' do
        expect(scraper.starts_at(event)).to eq(Time.new(2026, 11, 23, 0, 0, 0, '-06:00'))
      end
    end
  end

  describe 'recorded cassette provenance' do
    it 'replays a credential-free 200 XML response' do
      interaction = YAML.load_file(cassette_path).fetch('http_interactions').fetch(0)
      request = interaction.fetch('request')

      expect(interaction.dig('response', 'status', 'code')).to eq(200)
      expect(interaction.dig('response', 'body', 'string')).to include('EID=4323')
      expect(request.fetch('headers').keys.map(&:downcase)).not_to include(
        a_string_matching(/cookie|authorization|api[-_]?key/)
      )
    end
  end
end
