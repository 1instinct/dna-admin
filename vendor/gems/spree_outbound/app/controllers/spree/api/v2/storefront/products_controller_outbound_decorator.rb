# Preloads the link the serializer reads, so a listing doesn't query per product.
module Spree
  module Api
    module V2
      module Storefront
        module ProductsControllerOutboundDecorator
          private

          def scope_includes
            super.merge(outbound_link: [])
          end
        end
      end
    end
  end
end

unless Spree::Api::V2::Storefront::ProductsController < Spree::Api::V2::Storefront::ProductsControllerOutboundDecorator
  Spree::Api::V2::Storefront::ProductsController.prepend(
    Spree::Api::V2::Storefront::ProductsControllerOutboundDecorator
  )
end
