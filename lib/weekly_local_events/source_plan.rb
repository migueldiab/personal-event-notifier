# frozen_string_literal: true

require 'json'
require 'weekly_local_events/scraper_registry'

module WeeklyLocalEvents
  # Pure, offline resolution of the effective source plan for a run.
  #
  # Mirrors ScraperRegistry#register_all / #active (including opt-in gates and
  # the "explicitly empty list = all registered" rule) without instantiating
  # scrapers, HTTP clients, or the Notifier.
  module SourcePlan
    LIST_REASONS = {
      'defaults' => 'default',
      'enabled_scrapers' => 'explicitly enabled',
      'sites' => 'in enabled list',
      'empty-is-all' => 'explicitly empty list = all registered'
    }.freeze

    module_function

    # @param config [WeeklyLocalEvents::Config, Object] a Config-like object
    # @return [Hash] the structured plan
    def build(config)
      resolved_from, configured_list = resolve_list(config)
      effective = resolved_from == 'empty-is-all' ? registered_names(config) : configured_list
      sources = ScraperRegistry::KNOWN_SCRAPERS.keys.map do |name|
        {
          name: name,
          active: gate_open?(config, name) && effective.include?(name),
          reason: reason_for(name, config, resolved_from, effective)
        }
      end

      {
        resolved_from: resolved_from,
        enabled: sources.select { |source| source[:active] }.map { |source| source[:name] },
        sources: sources,
        notifications_configured: notifications_configured?(config),
        warnings: warnings(config, configured_list)
      }
    end

    # Serialize a plan to the stable machine-readable JSON schema.
    #
    # @param plan [Hash] the plan returned by .build
    # @return [String]
    def to_json(plan)
      JSON.generate(
        'resolved_from' => plan[:resolved_from],
        'enabled' => plan[:enabled],
        'sources' => plan[:sources].map do |source|
          { 'name' => source[:name], 'active' => source[:active], 'reason' => source[:reason] }
        end,
        'notifications_configured' => plan[:notifications_configured],
        'warnings' => plan[:warnings]
      )
    end

    def resolve_list(config)
      list, origin = if config.respond_to?(:enabled_scrapers)
                       [config.enabled_scrapers.map(&:to_s), list_origin(config)]
                     elsif config.respond_to?(:sites)
                       [config.sites.map(&:to_s), 'sites']
                     else
                       [ScraperRegistry::DEFAULT_SCRAPERS, 'defaults']
                     end
      [list.empty? ? 'empty-is-all' : origin, list]
    end
    private_class_method :resolve_list

    # Config derives #enabled_scrapers from raw enabled_scrapers, then sites,
    # then Config::DEFAULTS[:sites]. Inspect raw to report which one won.
    def list_origin(config)
      raw = config.send(:raw) if config.respond_to?(:raw, true)
      return 'enabled_scrapers' unless raw.is_a?(Hash)
      return 'enabled_scrapers' unless raw['enabled_scrapers'].nil?
      return 'sites' unless raw['sites'].nil?

      'defaults'
    end
    private_class_method :list_origin

    def registered_names(config)
      ScraperRegistry::KNOWN_SCRAPERS.keys.select { |name| gate_open?(config, name) }
    end
    private_class_method :registered_names

    def gate_open?(config, name)
      predicate = ScraperRegistry::OPT_IN_SCRAPERS[name]
      return true unless predicate

      config.respond_to?(predicate) && config.public_send(predicate) == true
    end
    private_class_method :gate_open?

    def reason_for(name, config, resolved_from, effective)
      predicate = ScraperRegistry::OPT_IN_SCRAPERS[name]
      return closed_gate_reason(predicate) if predicate && !gate_open?(config, name)
      return 'not in enabled list' unless effective.include?(name)

      LIST_REASONS.fetch(resolved_from)
    end
    private_class_method :reason_for

    def closed_gate_reason(predicate)
      predicate == :eventbrite_api_enabled? ? 'credentials not configured' : 'opt-in flag off'
    end
    private_class_method :closed_gate_reason

    def notifications_configured?(config)
      return false unless config.respond_to?(:notifications_enabled?)

      config.notifications_enabled? == true
    end
    private_class_method :notifications_configured?

    def warnings(config, configured_list)
      names = (configured_list + configured_lists(config).flatten).uniq
      names.reject { |name| ScraperRegistry::KNOWN_SCRAPERS.key?(name) }
           .map { |name| "Unknown scraper '#{name}' (not in ScraperRegistry::KNOWN_SCRAPERS)" }
    end
    private_class_method :warnings

    def configured_lists(config)
      %i[enabled_scrapers sites].filter_map do |method|
        config.public_send(method).map(&:to_s) if config.respond_to?(method)
      end
    end
    private_class_method :configured_lists
  end
end
