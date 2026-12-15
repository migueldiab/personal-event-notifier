# frozen_string_literal: true

require 'spec_helper'
require 'fileutils'
require 'tmpdir'
require 'weekly_local_events/eventbrite_source_discovery'

RSpec.describe WeeklyLocalEvents::EventbriteSourceDiscovery do
  subject(:discovery) do
    described_class.new(
      listing_urls: listing_urls,
      cache_path: cache_path,
      max_pages: 2,
      max_sources: 2,
      ttl_days: 30,
      logger: logger,
      fetcher: fetcher,
      clock: -> { now }
    )
  end

  let(:tmpdir) { Dir.mktmpdir }
  let(:cache_path) { File.join(tmpdir, 'eventbrite_sources.json') }
  let(:logger) { instance_double(Logger, warn: nil) }
  let(:now) { Time.utc(2026, 12, 15, 12, 0, 0) }
  let(:listing_urls) { %w[https://example.test/a/ https://example.test/b/] }
  let(:pages) do
    {
      'https://example.test/a/' => html_with('2', '2', '1'),
      'https://example.test/a/?page=2' => html_with('3', '1'),
      'https://example.test/b/' => html_with('4', '4')
    }
  end
  let(:fetcher) { ->(url) { pages[url].to_s } }

  after { FileUtils.remove_entry(tmpdir) }

  def html_with(*venue_ids)
    venue_ids.map { |id| %({"primary_venue_id":"#{id}"}) }.join
  end

  it 'ranks venue IDs across listing pages by frequency and caps the list' do
    sources = discovery.discover

    expect(sources.map { |source| source['id'] }).to eq(%w[1 2])
    expect(sources).to all(include('type' => 'venue'))
    expect(sources.first['endpoint']).to eq('/v3/venues/1/events/')
  end

  it 'requests paginated URLs and skips later pages after an empty response' do
    requested = []
    paged = described_class.new(
      listing_urls: listing_urls,
      cache_path: cache_path,
      max_pages: 2,
      fetcher: lambda do |url|
        requested << url
        url.include?('/a/') ? html_with('1') : ''
      end
    )

    paged.discover

    expect(requested).to eq(
      ['https://example.test/a/', 'https://example.test/a/?page=2',
       'https://example.test/b/']
    )
  end

  it 'writes a reusable cache file' do
    discovery.discover

    payload = JSON.parse(File.read(cache_path))
    expect(payload['sources'].length).to eq(2)
    expect(payload['discovered_at']).to eq('2026-12-15T12:00:00Z')
    expect(payload['listing_urls']).to eq(listing_urls)
  end

  it 'uses a fresh cache instead of fetching the listing pages' do
    discovery.discover
    fetcher_calls = 0
    cached = described_class.new(
      cache_path: cache_path,
      fetcher: lambda do |_url|
        fetcher_calls += 1
        ''
      end,
      clock: -> { now + 86_400 }
    )

    sources = cached.discover

    expect(fetcher_calls).to eq(0)
    expect(sources.map { |source| source['id'] }).to eq(%w[1 2])
  end

  it 'refreshes an expired cache' do
    discovery.discover
    pages.replace('https://example.test/a/' => html_with('4', '5'))
    stale = described_class.new(
      listing_urls: listing_urls,
      cache_path: cache_path,
      max_pages: 2,
      fetcher: fetcher,
      clock: -> { now + (31 * 86_400) }
    )

    sources = stale.discover

    expect(sources.map { |source| source['id'] }).to eq(%w[4 5])
  end

  it 'falls back to a stale cache when the listing pages cannot be fetched' do
    discovery.discover
    offline = described_class.new(
      listing_urls: listing_urls,
      cache_path: cache_path,
      fetcher: ->(_url) { '' },
      clock: -> { now + (31 * 86_400) },
      logger: logger
    )

    sources = offline.discover

    expect(sources.map { |source| source['id'] }).to eq(%w[1 2])
    expect(logger).to have_received(:warn).with(/stale cache/)
  end

  it 'returns an empty list when no venues can be discovered' do
    empty = described_class.new(
      listing_urls: listing_urls,
      cache_path: cache_path,
      fetcher: ->(_url) { '<html></html>' },
      logger: logger
    )

    expect(empty.discover).to eq([])
  end
end
