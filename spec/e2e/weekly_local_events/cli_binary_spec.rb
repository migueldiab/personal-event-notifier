# frozen_string_literal: true

require 'spec_helper'
require 'open3'
require 'rbconfig'
require 'tmpdir'

RSpec.describe 'bin/weekly_local_events binary' do # rubocop:disable RSpec/DescribeClass
  let(:cli_path) { File.join(REPO_ROOT, 'bin', 'weekly_local_events') }

  def clean_env(extra = {})
    env = ENV.to_h.reject { |key, _value| key.start_with?('TELEGRAM_', 'NOTIFICATION_') }
    env['BUNDLE_GEMFILE'] = File.join(REPO_ROOT, 'Gemfile')
    rubyopt = env.fetch('RUBYOPT', nil)
    env['RUBYOPT'] = [rubyopt, '-rbundler/setup'].compact.join(' ') unless rubyopt&.include?('bundler/setup')
    env.merge(extra)
  end

  # Run the real binary in a subprocess with a clean environment: no Telegram
  # credentials, an empty HOME (no ~/.hermes config), and bundler setup so the
  # vendored gems resolve. --help and invalid --days must work without config;
  # the weekly_local_sites case passes dummy credentials because the CLI loads
  # and validates config before dispatching the subcommand.
  def run_binary(*args, env: {})
    Dir.mktmpdir do |home|
      Open3.capture3(clean_env(env).merge('HOME' => home), RbConfig.ruby, '-Ilib', cli_path, *args, chdir: REPO_ROOT)
    end
  end

  it 'is executable' do
    expect(File.executable?(cli_path)).to be(true)
  end

  it 'prints usage and exits 0 for --help without any config' do
    stdout, _stderr, status = run_binary('--help')

    expect(status.exitstatus).to eq(0)
    expect(stdout).to include('Usage: weekly_local_events')
  end

  it 'exits 2 for --days 0 without any config' do
    _stdout, stderr, status = run_binary('--days', '0')

    expect(status.exitstatus).to eq(2)
    expect(stderr).to include('--days must be a positive integer')
  end

  it 'exits 2 for --days 999 without any config' do
    _stdout, stderr, status = run_binary('--days', '999')

    expect(status.exitstatus).to eq(2)
    expect(stderr).to include('--days must be <= 365')
  end

  it 'exits 2 when weekly_local_sites is given no argument' do
    _stdout, stderr, status = run_binary(
      'weekly_local_sites',
      env: { 'TELEGRAM_BOT_TOKEN' => 'test-token', 'NOTIFICATION_CHANNEL_ID' => '-1000' }
    )

    expect(status.exitstatus).to eq(2)
    expect(stderr).to include('weekly_local_sites requires an argument')
  end
end
