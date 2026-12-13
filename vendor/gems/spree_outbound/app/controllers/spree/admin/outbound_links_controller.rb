module Spree
  module Admin
    # One link per product, edited on its own product tab.
    class OutboundLinksController < Spree::Admin::BaseController
      before_action :load_product_and_link

      def edit; end

      def update
        if @outbound_link.update(link_params)
          flash[:success] = 'Outbound link saved'
          redirect_to spree.edit_admin_product_outbound_link_path(@product)
        else
          render :edit
        end
      end

      def destroy
        @outbound_link.destroy if @outbound_link.persisted?
        flash[:success] = 'Outbound link removed. This product can be added to a cart again.'
        redirect_to spree.edit_admin_product_path(@product)
      end

      private

      def model_class
        Spree::OutboundLink
      end

      def load_product_and_link
        @product = Spree::Product.friendly.find(params[:product_id])
        @outbound_link = @product.outbound_link || Spree::OutboundLink.new(product: @product)
        return unless @outbound_link.persisted?

        @clicks_by_source = @outbound_link.clicks.where('created_at > ?', 30.days.ago).group(:source).count
      end

      def link_params
        params.require(:outbound_link).permit(:url, :merchant, :show_price)
      end
    end
  end
end
