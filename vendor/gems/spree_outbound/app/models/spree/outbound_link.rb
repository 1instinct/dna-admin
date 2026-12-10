module Spree
  # Where a product is really sold. A product with one is outbound: it is listed like any other,
  # can't be added to a cart, and its button sends the buyer to the merchant.
  class OutboundLink < Spree::Base
    belongs_to :product, class_name: 'Spree::Product', inverse_of: :outbound_link, touch: true
    has_many :clicks, class_name: 'Spree::OutboundClick', dependent: :delete_all, inverse_of: :outbound_link

    before_validation { self.url = url.strip if url }

    validates :merchant, presence: true, length: { maximum: 60 }
    validates :product_id, uniqueness: true
    validate :url_is_safe

    private

    def url_is_safe
      errors.add(:url, 'must be a full https:// address') unless SpreeOutbound::Url.valid?(url)
    end
  end
end
