Deface::Override.new(
  virtual_path: 'spree/admin/shared/_product_tabs',
  name: 'add_outbound_link_product_tab',
  insert_bottom: "[data-hook='admin_product_tabs']",
  text: <<~ERB
    <% if can?(:admin, Spree::OutboundLink) && !@product.deleted? %>
      <li>
        <%= link_to_with_icon 'exit.svg', 'Outbound link',
          spree.edit_admin_product_outbound_link_url(@product),
          class: "nav-link \#{'active' if current == :outbound_link}" %>
      </li>
    <% end %>
  ERB
)
