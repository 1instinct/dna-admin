require_relative 'lib/spree_outbound/version'

Gem::Specification.new do |s|
  s.name        = 'spree_outbound'
  s.version     = SpreeOutbound::VERSION
  s.summary     = 'Outbound products for Spree: curate products sold elsewhere through affiliate links'
  s.description = 'Spree 4.x extension: a product can carry an outbound (affiliate) link. It is listed like any ' \
                  'other product, cannot be added to a cart, and sends buyers to the merchant through a counted redirect.'
  s.authors     = ['1instinct']
  s.homepage    = 'https://github.com/1instinct/dna-admin'
  s.license     = 'BSD-3-Clause'
  s.required_ruby_version = '>= 2.5'

  s.files         = Dir['{app,config,db,lib}/**/*', 'README.md']
  s.require_paths = ['lib']

  s.add_dependency 'spree_core', '~> 4.2'
  s.add_dependency 'spree_api', '~> 4.2'
  s.add_dependency 'spree_backend', '~> 4.2'
  s.add_dependency 'deface', '~> 1.5'
end
