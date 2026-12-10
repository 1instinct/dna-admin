# This migration comes from spree_outbound (originally 20261210120000)
class CreateSpreeOutboundLinks < ActiveRecord::Migration[6.1]
  def change
    create_table :spree_outbound_links do |t|
      t.bigint :product_id, null: false
      t.text :url, null: false
      t.string :merchant, null: false
      t.boolean :show_price, null: false, default: false
      t.timestamps
    end
    add_index :spree_outbound_links, :product_id, unique: true

    create_table :spree_outbound_clicks do |t|
      t.references :outbound_link, null: false, index: false,
                                   foreign_key: { to_table: :spree_outbound_links, on_delete: :cascade }
      t.string :visitor_hash, null: false
      t.string :source
      t.string :referrer_host
      t.datetime :created_at, null: false
    end
    add_index :spree_outbound_clicks, %i[outbound_link_id visitor_hash created_at],
              name: 'index_spree_outbound_clicks_on_link_visitor_time'
  end
end
