# frozen_string_literal: true

require 'rspec/core/rake_task'
require 'rubocop/rake_task'

desc 'Run the RSpec suite'
RSpec::Core::RakeTask.new(:test) do |t|
  t.rspec_opts = ['--format documentation', '--color']
end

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

desc 'Run the specs (default)'
task default: :test
