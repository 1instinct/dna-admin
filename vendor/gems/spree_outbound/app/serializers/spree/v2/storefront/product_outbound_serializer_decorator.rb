# `outbound` on the storefront product JSON: null for a product sold here, otherwise
# { merchant, show_price, path }. The merchant URL itself is not exposed; clients link to `path`
# on this server, which counts the click and redirects.
module Spree
  module V2
    module Storefront
      module ProductOutboundSerializerDecorator
        def self.apply(serializer)
          serializer.attribute(:outbound) do |product|
            link = product.outbound_link
            link && {
              merchant: link.merchant,
              show_price: link.show_price,
              path: "/api/v1/outbound/#{ERB::Util.url_encode(product.slug)}"
            }
          end
        end
      end
    end
  end
end

Spree::V2::Storefront::ProductOutboundSerializerDecorator.apply(Spree::V2::Storefront::ProductSerializer)
# 1instinct/spree has a second serializer for wholesale accounts.
if File.exist?(Spree::Api::Engine.root.join('app/serializers/spree/v2/storefront/wholesale_product_serializer.rb'))
  Spree::V2::Storefront::ProductOutboundSerializerDecorator.apply(Spree::V2::Storefront::WholesaleProductSerializer)
end
