# frozen_string_literal: true

require 'spec_helper'
require 'json'
require 'stringio'

RSpec.describe 'weekly_local_events CLI' do # rubocop:disable RSpec/DescribeClass
  describe 'weekly_local_sites all' do
    let(:cli_path) { File.expand_path('../../../bin/weekly_local_events', __dir__) }
    let(:logger) { instance_double(Logger, info: nil, warn: nil, error: nil) }
    let(:config) { instance_double(WeeklyLocalEvents::Config, logger: logger) }

    let(:cedar_event) do
      instance_double(WeeklyLocalEvents::Event, source: 'cedar_park', to_hash: { 'source' => 'cedar_park' })
    end
    let(:rss_event) do
      instance_double(WeeklyLocalEvents::Event, source: 'cedar_park_rss', to_hash: { 'source' => 'cedar_park_rss' })
    end
    let(:cedar_scraper) do
      instance_double(WeeklyLocalEvents::BaseScraper, name: 'cedar_park', scrape: [cedar_event])
    end
    let(:rss_scraper) do
      instance_double(WeeklyLocalEvents::BaseScraper, name: 'cedar_park_rss', scrape: [rss_event])
    end
    let(:registry) do
      instance_double(
        WeeklyLocalEvents::ScraperRegistry,
        active: [cedar_scraper],
        all: [cedar_scraper, rss_scraper]
      )
    end
    let(:aggregator) do
      instance_double(WeeklyLocalEvents::Aggregator, aggregate: [cedar_event])
    end

    before do
      allow(WeeklyLocalEvents::Config).to receive(:load_env_file)
      allow(WeeklyLocalEvents::Config).to receive(:new).and_return(config)
      allow(WeeklyLocalEvents::ScraperRegistry).to receive(:new).and_return(registry)
      allow(WeeklyLocalEvents::Aggregator).to receive(:new).and_return(aggregator)
    end

    it 'runs the active sources instead of every registered source' do
      output, exit_status = run_cli('weekly_local_sites', 'all', '--json')

      expect(exit_status).to eq(0)
      expect(JSON.parse(output)).to include(
        'total' => 1,
        'sources' => { 'cedar_park' => 1 }
      )
      expect(registry).to have_received(:active)
      expect(registry).not_to have_received(:all)
      expect(cedar_scraper).to have_received(:scrape)
      expect(rss_scraper).not_to have_received(:scrape)
    end

    it 'loads the project .env before constructing config' do
      call_order = []
      allow(WeeklyLocalEvents::Config).to receive(:load_env_file) { call_order << :load_env_file }
      allow(WeeklyLocalEvents::Config).to receive(:new) do
        call_order << :config_new
        config
      end

      _output, exit_status = run_cli('weekly_local_sites', 'all', '--json')

      expect(exit_status).to eq(0)
      expect(call_order).to eq(%i[load_env_file config_new])
    end

    def run_cli(*argv)
      original_argv = ARGV.dup
      original_stdout = $stdout
      original_verbose = $VERBOSE
      captured = StringIO.new
      exit_status = nil
      begin
        ARGV.replace(argv)
        $stdout = captured
        $VERBOSE = nil
        load cli_path
      rescue SystemExit => e
        exit_status = e.status
      ensure
        $stdout = original_stdout
        $VERBOSE = original_verbose
        ARGV.replace(original_argv)
        remove_cli_constants
      end
      [captured.string, exit_status]
    end

    # Loading the script defines top-level constants. Remove them so another
    # example (or spec file) can load the CLI without redefinition warnings.
    def remove_cli_constants
      %i[
        SCRIPT_DIR GEM_LIB_DIR EXIT_SUCCESS EXIT_ERROR EXIT_CONFIG_ERROR
        EXIT_NO_EVENTS DEFAULT_DAYS
      ].each do |name|
        # rubocop:disable-next RSpec/RemoveConst -- the script owns these constants.
        Object.send(:remove_const, name) if Object.const_defined?(name, false)
      end
    end
  end
end
