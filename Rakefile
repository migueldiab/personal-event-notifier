# frozen_string_literal: true

require 'rspec/core/rake_task'
require 'rubocop/rake_task'

namespace :test do
  desc 'Run unit specs'
  RSpec::Core::RakeTask.new(:unit) do |t|
    t.pattern = 'spec/unit/**/*_spec.rb'
  end

  desc 'Run integration specs'
  RSpec::Core::RakeTask.new(:integration) do |t|
    t.pattern = 'spec/integration/**/*_spec.rb'
  end

  desc 'Run contract specs'
  RSpec::Core::RakeTask.new(:contract) do |t|
    t.pattern = 'spec/contract/**/*_spec.rb'
  end

  desc 'Run end-to-end (subprocess) specs'
  RSpec::Core::RakeTask.new(:e2e) do |t|
    t.pattern = 'spec/e2e/**/*_spec.rb'
  end

  desc 'Run all specs (unit, integration, contract, e2e)'
  RSpec::Core::RakeTask.new(:all) do |t|
    t.pattern = 'spec/**/*_spec.rb'
  end
end

desc 'Run the specs (default)'
task test: %w[test:unit test:integration test:contract]

desc 'Run RuboCop'
RuboCop::RakeTask.new(:lint) do |t|
  # One argv token per option: passing "--format progress" as a single string
  # makes rubocop abort with "invalid option: --format progress".
  t.options = ['--format', 'progress']
end

desc 'Autocorrect RuboCop offenses (safe correctors only)'
task :format do
  sh 'rubocop -a'
end

task default: :test
