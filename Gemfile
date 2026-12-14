# frozen_string_literal: true

source 'https://rubygems.org'

ruby '>= 3.0'

# Core
gem 'activemodel', '~> 7.2'
gem 'activesupport', '~> 7.2'
gem 'dotenv'
gem 'httparty'
gem 'nokogiri'
gem 'pdf-reader'
gem 'rake'
gem 'tzinfo'

group :development do
  gem 'rubocop', require: false
  gem 'rubocop-rake'
  gem 'rubocop-rspec'
end

group :development, :test do
  gem 'rspec'
end

group :test do
  gem 'factory_bot'
  gem 'faker'
  gem 'simplecov', require: false
  gem 'vcr', require: false
  gem 'webmock'
end
