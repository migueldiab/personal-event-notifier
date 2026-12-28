# frozen_string_literal: true

require 'spec_helper'
require 'json'
require 'tempfile'
require 'weekly_local_events/config'
require 'weekly_local_events/source_plan'

RSpec.describe WeeklyLocalEvents::SourcePlan do
  let(:config_file) { Tempfile.new(['source-plan-config', '.yml']) }
  let(:config_path) { config_file.path }
  let(:yaml_content) { {} }
  let(:known_names) { WeeklyLocalEvents::ScraperRegistry::KNOWN_SCRAPERS.keys }
  let(:env_keys) do
    %w[NOTIFICATION_CHANNEL_ID TELEGRAM_BOT_TOKEN AUSTIN_EVENT_SITES ENABLED_SCRAPERS
       ENABLE_CEDAR_PARK_CALENDAR EVENTBRITE_PRIVATE_TOKEN EVENTBRITE_CLIENT_ID EVENTBRITE_CLIENT_SECRET]
  end

  # Isolate both credential presence and list overrides from the developer's ENV.
  around do |example|
    originals = env_keys.to_h { |key| [key, ENV.delete(key)] }
    example.run
  ensure
    originals.each { |key, value| value.nil? ? ENV.delete(key) : (ENV[key] = value) }
  end

  before do
    File.write(config_path, yaml_content.to_yaml)
    allow(File).to receive(:expand_path).and_call_original
    allow(File).to receive(:expand_path).with('~/.hermes/weekly_local_events/config.yml')
                                        .and_return(config_path)
  end

  after { config_file.close! }

  def build_config(**kwargs)
    WeeklyLocalEvents::Config.new(require_credentials: false, **kwargs)
  end

  def reason_for(plan, name)
    plan.fetch(:sources).find { |source| source.fetch(:name) == name }.fetch(:reason)
  end

  def active_for(plan, name)
    plan.fetch(:sources).find { |source| source.fetch(:name) == name }.fetch(:active)
  end

  describe '.build' do
    context 'with default configuration' do
      let(:plan) { described_class.build(build_config) }

      it 'uses defaults and lists every known source in KNOWN_SCRAPERS order' do
        expect(plan.fetch(:resolved_from)).to eq('defaults')
        expect(plan.fetch(:sources).map { |source| source.fetch(:name) }).to eq(known_names)
        expect(plan.fetch(:enabled)).to eq(
          %w[austin_chronicle do512 community_impact eventbrite_austin visit_cedar_park cedar_park]
        )
        expect(plan.fetch(:notifications_configured)).to be(false)
        expect(plan.fetch(:warnings)).to eq([])
      end

      it 'uses stable reasons for default, credential-gated and opt-in sources' do
        expect(reason_for(plan, 'austin_chronicle')).to eq('default')
        expect(reason_for(plan, 'austin_chronicle_rss')).to eq('not in enabled list')
        expect(reason_for(plan, 'eventbrite_api')).to eq('credentials not configured')
        expect(reason_for(plan, 'cedar_park_calendar')).to eq('opt-in flag off')
      end
    end

    context 'when enabled_scrapers overrides sites' do
      let(:yaml_content) do
        { 'sites' => %w[do512], 'enabled_scrapers' => %w[cedar_park austin_chronicle] }
      end
      let(:plan) { described_class.build(build_config) }

      it 'resolves from enabled_scrapers in KNOWN_SCRAPERS order' do
        expect(plan.fetch(:resolved_from)).to eq('enabled_scrapers')
        expect(plan.fetch(:enabled)).to eq(%w[austin_chronicle cedar_park])
        expect(reason_for(plan, 'austin_chronicle')).to eq('explicitly enabled')
        expect(reason_for(plan, 'do512')).to eq('not in enabled list')
      end
    end

    context 'when only sites is configured' do
      let(:yaml_content) { { 'sites' => %w[community_impact do512] } }
      let(:plan) { described_class.build(build_config) }

      it 'falls back to sites and marks active sources as in enabled list' do
        expect(plan.fetch(:resolved_from)).to eq('sites')
        expect(plan.fetch(:enabled)).to eq(%w[do512 community_impact])
        expect(reason_for(plan, 'do512')).to eq('in enabled list')
        expect(reason_for(plan, 'austin_chronicle')).to eq('not in enabled list')
      end
    end

    context 'when the source list is explicitly empty' do
      let(:yaml_content) { { 'enabled_scrapers' => [] } }
      let(:plan) { described_class.build(build_config) }

      it 'activates all registered sources excluding closed opt-in gates' do
        expected = known_names - %w[cedar_park_calendar eventbrite_api]

        expect(plan.fetch(:resolved_from)).to eq('empty-is-all')
        expect(plan.fetch(:enabled)).to eq(expected)
        expect(reason_for(plan, 'austin_chronicle_rss')).to eq('explicitly empty list = all registered')
        expect(reason_for(plan, 'cedar_park_rss')).to eq('explicitly empty list = all registered')
        expect(reason_for(plan, 'eventbrite_api')).to eq('credentials not configured')
      end
    end

    context 'when Eventbrite API credentials are absent or present' do
      let(:yaml_content) { { 'enabled_scrapers' => %w[eventbrite_api] } }

      it 'gates eventbrite_api on missing credentials' do
        plan = described_class.build(build_config)

        expect(active_for(plan, 'eventbrite_api')).to be(false)
        expect(reason_for(plan, 'eventbrite_api')).to eq('credentials not configured')
      end

      it 'activates eventbrite_api when a private token is present' do
        ENV['EVENTBRITE_PRIVATE_TOKEN'] = 'dummy-token'
        plan = described_class.build(build_config)

        expect(active_for(plan, 'eventbrite_api')).to be(true)
        expect(reason_for(plan, 'eventbrite_api')).to eq('explicitly enabled')
      end

      it 'honors the predicate on a Config-like instance double' do
        config = instance_double(
          WeeklyLocalEvents::Config,
          enabled_scrapers: %w[eventbrite_api],
          sites: [],
          eventbrite_api_enabled?: true,
          enable_cedar_park_calendar?: false,
          notifications_enabled?: false
        )
        plan = described_class.build(config)

        expect(active_for(plan, 'eventbrite_api')).to be(true)
        expect(reason_for(plan, 'eventbrite_api')).to eq('explicitly enabled')
        expect(reason_for(plan, 'cedar_park_calendar')).to eq('opt-in flag off')
      end
    end

    context 'when cedar_park_calendar opt-in flag is toggled' do
      let(:yaml_content) { { 'enabled_scrapers' => %w[cedar_park_calendar] } }

      it 'keeps the source inactive when the flag is off' do
        plan = described_class.build(build_config)

        expect(active_for(plan, 'cedar_park_calendar')).to be(false)
        expect(reason_for(plan, 'cedar_park_calendar')).to eq('opt-in flag off')
      end

      it 'activates the source when the flag is on and it is listed' do
        ENV['ENABLE_CEDAR_PARK_CALENDAR'] = 'true'
        plan = described_class.build(build_config)

        expect(active_for(plan, 'cedar_park_calendar')).to be(true)
        expect(reason_for(plan, 'cedar_park_calendar')).to eq('explicitly enabled')
      end
    end

    context 'when configured lists contain unknown names' do
      let(:yaml_content) do
        { 'sites' => %w[do512 ghost_site], 'enabled_scrapers' => %w[austin_chronicle bogus_source] }
      end
      let(:plan) { described_class.build(build_config) }

      it 'warns once per unknown name and still resolves known sources' do
        expect(plan.fetch(:enabled)).to eq(%w[austin_chronicle])
        expect(plan.fetch(:warnings).size).to eq(2)
        expect(plan.fetch(:warnings).join).to include('bogus_source', 'ghost_site')
      end
    end

    context 'when notification credentials are configured' do
      it 'reports notifications_configured true' do
        ENV['TELEGRAM_BOT_TOKEN'] = '123456:ABC-DEF'
        ENV['NOTIFICATION_CHANNEL_ID'] = '-1004330304115'

        expect(described_class.build(build_config).fetch(:notifications_configured)).to be(true)
      end
    end
  end

  describe '.to_json' do
    it 'emits the stable schema with sources in KNOWN_SCRAPERS order' do
      json = JSON.parse(described_class.to_json(described_class.build(build_config)))

      expect(json.keys.sort).to eq(%w[enabled notifications_configured resolved_from sources warnings])
      expect(json.fetch('resolved_from')).to eq('defaults')
      expect(json.fetch('notifications_configured')).to be(false)
      expect(json.fetch('warnings')).to eq([])
      expect(json.fetch('enabled')).to eq(
        %w[austin_chronicle do512 community_impact eventbrite_austin visit_cedar_park cedar_park]
      )
      expect(json.fetch('sources').map { |source| source.fetch('name') }).to eq(known_names)
      expect(json.fetch('sources').first.keys.sort).to eq(%w[active name reason])
    end
  end
end
