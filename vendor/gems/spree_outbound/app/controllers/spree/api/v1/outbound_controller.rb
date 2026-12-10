module Spree
  module Api
    module V1
      # GET /api/v1/outbound/:slug?src=label -> 302 to the merchant. Public, no auth.
      # The destination only ever comes from the admin's saved link, never from the request, so
      # this can't be used as an open redirect. A failure to count never stops the buyer.
      class OutboundController < ActionController::API
        def show
          product = Spree::Product.find_by(slug: params[:slug].to_s)
          link = product.outbound_link if product&.available?
          return head :not_found unless link

          count(link) unless request.head?
          response.headers['Cache-Control'] = 'no-store'
          response.headers['X-Robots-Tag'] = 'noindex, nofollow'
          redirect_to link.url, status: :found
        end

        private

        def count(link)
          Spree::OutboundClick.record(
            link: link, ip: request.remote_ip, user_agent: request.user_agent,
            source: params[:src], referrer: request.referer
          )
        rescue ActiveRecord::ActiveRecordError => e
          Rails.logger.error("[outbound] click not counted: #{e.class}")
        end
      end
    end
  end
end
