# frozen_string_literal: true

source 'https://rubygems.org'

ruby '>= 3.0'

# Core
gem 'addressable'
gem 'dotenv-rails'
gem 'dry-struct'
gem 'dry-types'
gem 'httparty'
gem 'nokogiri'
gem 'pdf-reader'
gem 'rails', '~> 7.1'
gem 'rake'
gem 'telegram-bot'
gem 'tzinfo'

group :development do
  gem 'rubocop', require: false
  gem 'rubocop-rake'
  gem 'rubocop-rspec'
end

group :development, :test do
  gem 'rspec-rails', '>= 3.0'
end

group :test do
  gem 'factory_bot_rails'
  gem 'faker'
  gem 'simplecov', require: false
  gem 'vcr', require: false
  gem 'webmock'
end
