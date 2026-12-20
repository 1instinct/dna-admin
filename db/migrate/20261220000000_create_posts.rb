# Block-based posts (articles, news, journal entries) and their revision history.
#
# posts.content is the block document, { "version" => 1, "blocks" => [{ "id", "type", "data" }] },
# normalised and sanitised by Posts::Blocks before it is saved. A post is live when its status is
# published and published_at has passed, so a future published_at is a scheduled post and needs
# no job to go live.
class CreatePosts < ActiveRecord::Migration[6.1]
  def change
    create_table :posts do |t|
      t.string :title, null: false, default: ''
      t.string :slug
      t.text :excerpt
      t.jsonb :content, null: false, default: { 'version' => 1, 'blocks' => [] }
      t.string :status, null: false, default: 'draft' # draft | published | archived
      t.datetime :published_at
      t.bigint :author_id
      t.bigint :featured_asset_id
      t.string :tags, array: true, null: false, default: []
      t.string :meta_title
      t.string :meta_description
      t.string :preview_token, null: false
      t.integer :word_count, null: false, default: 0
      t.integer :lock_version, null: false, default: 0
      t.timestamps
    end
    add_index :posts, :slug, unique: true
    add_index :posts, :preview_token, unique: true
    add_index :posts, %i[status published_at]
    add_index :posts, :author_id
    add_index :posts, :tags, using: :gin
    add_foreign_key :posts, :spree_users, column: :author_id, on_delete: :nullify
    add_foreign_key :posts, :content_assets, column: :featured_asset_id, on_delete: :nullify

    create_table :post_revisions do |t|
      t.bigint :post_id, null: false
      t.bigint :user_id
      t.string :kind, null: false # save | publish | autosave | restore
      t.string :title, null: false, default: ''
      t.text :excerpt
      t.jsonb :content, null: false, default: { 'version' => 1, 'blocks' => [] }
      t.timestamps
    end
    add_index :post_revisions, %i[post_id created_at]
    add_index :post_revisions, %i[post_id user_id kind]
    add_foreign_key :post_revisions, :posts, on_delete: :cascade
    add_foreign_key :post_revisions, :spree_users, column: :user_id, on_delete: :nullify
  end
end
