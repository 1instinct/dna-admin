module SpreeOutbound
  class Engine < ::Rails::Engine
    require 'spree/core'

    isolate_namespace Spree
    engine_name 'spree_outbound'

    config.generators { |gen| gen.test_framework :rspec }

    initializer 'spree_outbound.register_ability' do
      require 'spree_outbound/ability'
      Spree::Ability.register_ability(SpreeOutbound::Ability)
    end

    def self.activate
      Dir.glob(File.join(File.dirname(__FILE__), '../../app/**/*_decorator.rb')).sort.each do |file|
        Rails.configuration.cache_classes ? require(file) : load(file)
      end
    end

    config.to_prepare(&method(:activate).to_proc)
  end
end
