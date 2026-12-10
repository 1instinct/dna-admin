require 'cancan'

module SpreeOutbound
  # Lets Spree admins manage outbound links.
  class Ability
    include CanCan::Ability

    def initialize(user)
      return unless user.respond_to?(:has_spree_role?) && user.has_spree_role?('admin')

      can :manage, Spree::OutboundLink
    end
  end
end
