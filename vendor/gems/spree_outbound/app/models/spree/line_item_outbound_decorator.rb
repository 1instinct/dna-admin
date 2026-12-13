# The storefront hides Add to Cart for an outbound product; this is what stops a direct API call.
# Only a new line, or one pointed at another variant, is judged, so a past order stays editable
# when its product later becomes outbound.
module Spree
  module LineItemOutboundDecorator
    def self.prepended(base)
      base.validate :not_outbound
    end

    private

    def not_outbound
      return unless new_record? || variant_id_changed?
      return unless variant&.product&.outbound?

      errors.add(:base, 'This item is sold by another store and cannot be added to a cart.')
    end
  end
end

Spree::LineItem.prepend(Spree::LineItemOutboundDecorator) unless Spree::LineItem < Spree::LineItemOutboundDecorator
