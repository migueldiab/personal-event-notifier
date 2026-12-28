# frozen_string_literal: true

require 'spec_helper'
require 'fileutils'
require 'json'
require 'open3'
require 'rbconfig'
require 'tmpdir'

RSpec.describe 'bin/weekly_local_events weekly_local_sites list' do # rubocop:disable RSpec/DescribeClass
  let(:cli_path) { File.join(REPO_ROOT, 'bin', 'weekly_local_events') }
  let(:known_names) { WeeklyLocalEvents::ScraperRegistry::KNOWN_SCRAPERS.keys }

  def clean_env(extra = {})
    env = ENV.to_h.reject do |key, _value|
      key.start_with?('TELEGRAM_', 'NOTIFICATION_', 'EVENTBRITE_') ||
        %w[ENABLED_SCRAPERS AUSTIN_EVENT_SITES ENABLE_CEDAR_PARK_CALENDAR].include?(key)
    end
    env['BUNDLE_GEMFILE'] = File.join(REPO_ROOT, 'Gemfile')
    rubyopt = env.fetch('RUBYOPT', nil)
    env['RUBYOPT'] = [rubyopt, '-rbundler/setup'].compact.join(' ') unless rubyopt&.include?('bundler/setup')
    env.merge(extra)
  end

  # Run the real binary in an isolated project copy (bin/, lib/, .bundle/) with
  # an empty HOME. Config.load_env_file resolves .env relative to lib/, so
  # copying the code into a tmpdir keeps a developer's local .env out of these
  # examples unless explicitly passed via dotenv:.
  # The list command never constructs scrapers, an HTTP client, or a Notifier,
  # so no HTTP stubbing or network access is involved.
  def run_binary(*args, env: {}, config_yaml: nil, dotenv: nil)
    Dir.mktmpdir do |sandbox|
      %w[bin lib .bundle].each do |dir|
        source = File.join(REPO_ROOT, dir)
        FileUtils.cp_r(source, sandbox) if File.exist?(source)
      end
      File.write(File.join(sandbox, '.env'), dotenv) if dotenv
      home = File.join(sandbox, 'home')
      FileUtils.mkdir_p(home)
      if config_yaml
        config_dir = File.join(home, '.hermes', 'weekly_local_events')
        FileUtils.mkdir_p(config_dir)
        File.write(File.join(config_dir, 'config.yml'), config_yaml)
      end
      Open3.capture3(
        clean_env(env).merge('HOME' => home),
        RbConfig.ruby, '-Ilib', File.join(sandbox, 'bin', 'weekly_local_events'), *args,
        chdir: sandbox
      )
    end
  end

  it 'prints the offline plan with no credentials and an empty HOME' do
    stdout, stderr, status = run_binary('weekly_local_sites', 'list')

    expect(status.exitstatus).to eq(0)
    expect(stderr).to eq('')
    expect(stdout).to include('Resolved sources from: defaults')
    expect(stdout).not_to include('explicit empty = all registered')
    expect(stdout).to include('Notifications: NOT configured (TELEGRAM_BOT_TOKEN / NOTIFICATION_CHANNEL_ID missing)')
    expect(stdout).to include('Warnings: none')
    expect(stdout).to include('austin_chronicle', 'active (default)')
    expect(stdout).to include('eventbrite_api', 'inactive (Eventbrite credentials not configured)')
    expect(stdout).to include('cedar_park_calendar', 'inactive (opt-in flag enable_cedar_park_calendar off)')
    known_names.each { |name| expect(stdout).to include(name) }
  end

  it 'loads Telegram credentials from the project .env with non-overriding semantics' do
    stdout, _stderr, status = run_binary(
      'weekly_local_sites', 'list',
      dotenv: "TELEGRAM_BOT_TOKEN=dotenv-token\nNOTIFICATION_CHANNEL_ID=-1000\n"
    )

    expect(status.exitstatus).to eq(0)
    expect(stdout).to include('Notifications: configured')
  end

  it 'reports notifications as configured when dummy Telegram credentials are provided' do
    stdout, _stderr, status = run_binary(
      'weekly_local_sites', 'list',
      env: { 'TELEGRAM_BOT_TOKEN' => 'test-token', 'NOTIFICATION_CHANNEL_ID' => '-1000' }
    )

    expect(status.exitstatus).to eq(0)
    expect(stdout).to include('Notifications: configured')
  end

  it 'activates eventbrite_api when dummy Eventbrite credentials are provided' do
    stdout, _stderr, status = run_binary(
      'weekly_local_sites', 'list',
      env: { 'EVENTBRITE_PRIVATE_TOKEN' => 'dummy-token' }
    )

    expect(status.exitstatus).to eq(0)
    expect(stdout).to match(/eventbrite_api\s+active/)
  end

  it 'prints valid JSON matching the schema for --json before the subcommand' do
    stdout, _stderr, status = run_binary('--json', 'weekly_local_sites', 'list')

    expect(status.exitstatus).to eq(0)
    plan = JSON.parse(stdout)
    expect(plan.keys.sort).to eq(%w[enabled notifications_configured resolved_from sources warnings])
    expect(plan.fetch('resolved_from')).to eq('defaults')
    expect(plan.fetch('notifications_configured')).to be(false)
    expect(plan.fetch('warnings')).to eq([])
    expect(plan.fetch('sources').map { |source| source.fetch('name') }).to eq(known_names)
    expect(plan.fetch('enabled')).to eq(
      plan.fetch('sources').select { |source| source.fetch('active') }.map { |source| source.fetch('name') }
    )
    expect(plan.fetch('sources').first.keys.sort).to eq(%w[active name reason])
  end

  it 'prints the explicit empty list label when the configured list is empty' do
    stdout, _stderr, status = run_binary(
      'weekly_local_sites', 'list',
      env: { 'AUSTIN_EVENT_SITES' => '' }
    )

    expect(status.exitstatus).to eq(0)
    expect(stdout).to include('Resolved sources from: explicit empty list = all registered')
  end

  it 'exits 0 with a warning for unknown names in ENABLED_SCRAPERS' do
    stdout, _stderr, status = run_binary(
      'weekly_local_sites', 'list',
      env: { 'ENABLED_SCRAPERS' => 'austin_chronicle,bogus_source' }
    )

    expect(status.exitstatus).to eq(0)
    expect(stdout).to include('Warnings:')
    expect(stdout).to include('bogus_source')
    expect(stdout).not_to include('Warnings: none')
  end

  it 'exits 2 with a stderr message for invalid YAML config' do
    _stdout, stderr, status = run_binary('weekly_local_sites', 'list', config_yaml: '{ invalid yaml: [broken')

    expect(status.exitstatus).to eq(2)
    expect(stderr).to include('Configuration error', 'Invalid YAML')
  end

  it 'documents the list subcommand in --help' do
    stdout, _stderr, status = run_binary('--help')

    expect(status.exitstatus).to eq(0)
    expect(stdout).to include('weekly_local_sites list', 'weekly_local_events --json weekly_local_sites list')
  end
end
