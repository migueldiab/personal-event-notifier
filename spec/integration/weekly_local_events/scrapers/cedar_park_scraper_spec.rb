# frozen_string_literal: true

require 'spec_helper'
require 'weekly_local_events/scrapers/cedar_park_scraper'

RSpec.describe WeeklyLocalEvents::Scrapers::CedarParkScraper do
  let(:config) { WeeklyLocalEvents::Config.defaults_only }
  let(:scraper) { described_class.new(config) }

  def item_xml(title:, eid:, dates: nil, times: nil, location: nil, link: nil,
               category: nil, description: nil, price: nil)
    parts = ['<item>', "<title>#{title}</title>"]
    parts << "<link>#{link || "https://www.cedarparktexas.gov/Calendar.aspx?EID=#{eid}"}</link>"
    parts << "<description>#{description}</description>" if description
    parts << "<category>#{category}</category>" if category
    parts << "<price>#{price}</price>" if price
    parts << "<calendarEvent:EventDates>#{dates}</calendarEvent:EventDates>" if dates
    parts << "<calendarEvent:EventTimes>#{times}</calendarEvent:EventTimes>" if times
    parts << "<calendarEvent:Location>#{location}</calendarEvent:Location>" if location
    parts << '</item>'
    parts.join("\n")
  end

  def feed_xml(items, channel_extras: '')
    <<~XML
      <?xml version="1.0"?>
      <rss version="2.0" xmlns:calendarEvent="https://www.cedarparktexas.gov/Calendar.aspx"
           xmlns:atom="http://www.w3.org/2005/Atom">
        <channel>
          <title>Cedar Park, TX - Calendar</title>
          #{channel_extras}
          #{items.join("\n")}
        </channel>
      </rss>
    XML
  end

  describe 'constants and configuration' do
    it 'exposes the cedar_park source and the live feed endpoints' do
      expect(described_class::SOURCE_NAME).to eq('cedar_park')
      expect(described_class::BASE_URL).to eq('https://www.cedarparktexas.gov')
      expect(described_class::EVENTS_PATH).to start_with('/RSSFeed.aspx?')
      expect(described_class::FEED_URL).to eq(
        'https://www.cedarparktexas.gov/RSSFeed.aspx?CID=All-calendar.xml&ModID=58'
      )
    end

    it 'uses the city Parks & Recreation default venue with its street address' do
      venue = scraper.default_venue

      expect(venue.name).to eq('Cedar Park Parks & Recreation')
      expect(venue.address).to eq('1435 Main Street')
      expect(venue.city).to eq('Cedar Park')
      expect(venue.state).to eq('TX')
      expect(venue.zip).to eq('78613')
    end
  end

  describe '#parse_response' do
    let(:feed) do
      feed_xml(
        [
          item_xml(
            title: 'Date and time range',
            eid: '1001',
            dates: 'November 23, 2026',
            times: '06:00 PM - 09:00 PM',
            location: '450 Cypress Creek Road, Cedar Park, TX 78613',
            category: 'Meetings',
            description: '&lt;p&gt;A real event with prose.&lt;/p&gt;',
            price: '$12.00'
          ),
          item_xml(
            title: 'Date only',
            eid: '1002',
            link: '/Calendar.aspx?EID=1002',
            dates: '12/01/2026'
          ),
          item_xml(title: 'No date', eid: '1003'),
          item_xml(title: 'No url', eid: '1004', link: '', dates: 'November 24, 2026'),
          item_xml(
            title: 'CANCELLED: Flashback Friday',
            eid: '1005',
            dates: 'November 25, 2026',
            times: '06:00 PM - 09:00 PM'
          ),
        ]
      )
    end

    let(:parsed) { scraper.parse_response(feed) }

    it 'parses date+time and date-only items, skipping items missing a date or url' do
      expect(parsed.map(&:title)).to eq(
        ['Date and time range', 'Date only', 'CANCELLED: Flashback Friday']
      )
    end

    it 'normalizes time ranges and resolves relative links' do
      expect(parsed.first.begin_time).to eq('18:00')
      expect(parsed.first.end_time).to eq('21:00')
      expect(parsed.first.url).to eq('https://www.cedarparktexas.gov/Calendar.aspx?EID=1001')
      expect(parsed[1].url).to eq('https://www.cedarparktexas.gov/Calendar.aspx?EID=1002')
      expect(parsed[1].date).to eq(Date.new(2026, 12, 1))
    end

    it 'keeps a specific venue when the feed carries a street address' do
      venue = parsed.first.venue

      expect(venue.name).to eq('450 Cypress Creek Road, Cedar Park, TX 78613')
      expect(venue.address).to eq('450 Cypress Creek Road')
      expect(venue.city).to eq('Cedar Park')
      expect(venue.state).to eq('TX')
      expect(venue.zip).to eq('78613')
    end

    it 'falls back to the default venue when the location is generic' do
      expect(parsed.last.venue.name).to eq('Cedar Park Parks & Recreation')
    end

    it 'carries category, description and price when available' do
      first = parsed.first

      expect(first.category).to eq('Meetings')
      expect(first.description).to eq('A real event with prose.')
      expect(first.price_cents).to eq(1200)
      expect(parsed[1].price_cents).to be_nil
    end

    it 'flags CANCELLED titles while keeping the original title' do
      expect(parsed.last.title).to eq('CANCELLED: Flashback Friday')
      expect(parsed.last.tags).to include('cancelled')
    end

    it 'returns no events for nil, empty or non-feed bodies' do
      expect(scraper.parse_response(nil)).to eq([])
      expect(scraper.parse_response('')).to eq([])
      expect(scraper.parse_response('<html><body>no items</body></html>')).to eq([])
    end

    it 'accepts an already-parsed XML document' do
      doc = Nokogiri::XML(feed)

      expect(scraper.parse_response(doc).map(&:title)).to eq(parsed.map(&:title))
    end
  end

  describe 'pagination' do
    let(:first_url) { described_class::FEED_URL }
    let(:second_url) { "#{first_url}&page=2" }

    it 'follows an advertised next page and deduplicates repeated EIDs' do
      first_page = feed_xml(
        [item_xml(title: 'First', eid: '2001', dates: 'December 1, 2026')],
        channel_extras: %(<atom:link rel="next" href="#{second_url.gsub("&", "&amp;")}" />)
      )
      second_page = feed_xml(
        [
          item_xml(title: 'First (duplicate)', eid: '2001', dates: 'December 1, 2026'),
          item_xml(title: 'Second', eid: '2002', dates: 'December 2, 2026'),
        ]
      )
      stub_request(:get, first_url)
        .to_return(status: 200, body: first_page, headers: { 'Content-Type' => 'text/xml' })
      stub_request(:get, second_url)
        .to_return(status: 200, body: second_page, headers: { 'Content-Type' => 'text/xml' })

      expect(scraper.events.map(&:title)).to eq(%w[First Second])
    end
  end
end
