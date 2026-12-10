module Spree
  module ProductOutboundDecorator
    def self.prepended(base)
      # No dependent: :destroy. Products are soft-deleted, and a restored one that had lost its
      # link would come back purchasable.
      base.has_one :outbound_link, class_name: 'Spree::OutboundLink', inverse_of: :product
    end

    def outbound?
      outbound_link.present?
    end
  end
end

Spree::Product.prepend(Spree::ProductOutboundDecorator) unless Spree::Product < Spree::ProductOutboundDecorator
