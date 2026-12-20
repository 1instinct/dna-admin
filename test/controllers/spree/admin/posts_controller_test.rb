require 'test_helper'

# The Rails admin's posts list and block editor endpoints (Spree::Admin::PostsController).
class Spree::Admin::PostsControllerTest < ActionDispatch::IntegrationTest
  include Warden::Test::Helpers

  setup do
    Rails.cache.clear
    unless Spree::Store.default.persisted?
      Spree::Store.create!(name: 'Test Store', url: 'test.example.com', code: "posts-#{SecureRandom.hex(3)}",
                           mail_from_address: 'store@example.com', default_currency: 'USD', default: true)
    end
    @admin = create(:user, email: 'editor@example.com')
    @admin.spree_roles << Spree::Role.find_or_create_by!(name: 'admin')
    login_as(@admin, scope: :spree_user)
    @post = Posts::Editor.create!(user: @admin, attributes: { title: 'Field notes' })
  end

  teardown { Warden.test_reset! }

  def json
    JSON.parse(response.body)
  end

  def blocks(text)
    { version: 1, blocks: [{ type: 'paragraph', data: { text: text } }] }
  end

  def send_json(method, path, body = {})
    send(method, path, params: body.to_json, headers: { 'CONTENT_TYPE' => 'application/json', 'ACCEPT' => 'application/json' })
  end

  test 'index lists posts by status tab and search' do
    Post.create!(title: 'Out now', content: blocks('x'), status: 'published')
    get '/admin/posts'
    assert_response :success
    assert_select '#listing_posts tr', minimum: 3
    assert_select 'a', text: 'Field notes'

    get '/admin/posts', params: { status: 'published' }
    assert_response :success
    assert_select 'a', text: 'Out now'
    assert_select 'a', text: 'Field notes', count: 0

    get '/admin/posts', params: { q: 'field' }
    assert_select 'a', text: 'Out now', count: 0
  end

  test 'new post makes a draft and opens the editor' do
    assert_difference -> { Post.count }, 1 do
      post '/admin/posts'
    end
    assert_redirected_to "/admin/posts/#{Post.last.id}/edit"
    follow_redirect!
    assert_response :success
    assert_select '#post-editor[data-config]'
    assert_select 'script[src*="@editorjs/editorjs@"][integrity^="sha384-"]'
    assert_select '#post-media-modal'
  end

  test 'show returns the editor payload' do
    get "/admin/posts/#{@post.id}.json"

    assert_response :success
    assert_equal 'Field notes', json['data']['title']
    assert_equal 'draft', json['data']['display_status']
    assert_equal @post.lock_version, json['data']['lock_version']
    assert_nil json['autosave']
  end

  test 'autosave, save, publish and unpublish with the lock version' do
    send_json :patch, "/admin/posts/#{@post.id}/autosave.json", post: { content: blocks('typing') }, lock_version: @post.lock_version
    assert_response :success
    assert_equal 'post', json['saved']
    lock = json['data']['lock_version']

    send_json :patch, "/admin/posts/#{@post.id}.json", post: { title: 'Field notes, day one', tags: %w[Garden] }, lock_version: lock
    assert_response :success
    assert_equal %w[garden], json['data']['tags']
    lock = json['data']['lock_version']

    send_json :post, "/admin/posts/#{@post.id}/publish.json", post: { content: blocks('final') }, lock_version: lock
    assert_response :success
    assert_equal 'published', json['data']['display_status']
    lock = json['data']['lock_version']

    send_json :patch, "/admin/posts/#{@post.id}/autosave.json", post: { content: blocks('next edit') }, lock_version: lock
    assert_equal 'revision', json['saved']
    assert_equal 'final', @post.reload.blocks.first['data']['text']

    send_json :post, "/admin/posts/#{@post.id}/unpublish.json", lock_version: lock
    assert_response :success
    assert_equal 'draft', json['data']['status']
  end

  test 'a stale lock version is 409 with the current post' do
    send_json :patch, "/admin/posts/#{@post.id}.json", post: { title: 'First' }, lock_version: @post.lock_version
    send_json :patch, "/admin/posts/#{@post.id}.json", post: { title: 'Second' }, lock_version: @post.lock_version

    assert_response :conflict
    assert_equal 'conflict', json['error']['code']
    assert_equal 'First', json['data']['title']
  end

  test 'invalid blocks and an incomplete publish are 422 with details' do
    send_json :patch, "/admin/posts/#{@post.id}.json", post: { content: { blocks: [{ type: 'raw_html' }] } }, lock_version: @post.lock_version
    assert_response :unprocessable_entity
    assert_equal 'invalid', json['error']['code']
    assert_includes json['error']['details'].join, 'unknown type "raw_html"'

    send_json :post, "/admin/posts/#{@post.id}/publish.json", post: {}, lock_version: @post.lock_version
    assert_response :unprocessable_entity
    assert_includes json['error']['details'], "Content can't be empty when the post is published"
  end

  test 'revisions list and restore' do
    send_json :patch, "/admin/posts/#{@post.id}.json", post: { content: blocks('one') }, lock_version: @post.lock_version
    send_json :patch, "/admin/posts/#{@post.id}.json", post: { content: blocks('two') }, lock_version: json['data']['lock_version']
    lock = json['data']['lock_version']

    get "/admin/posts/#{@post.id}/revisions.json"
    assert_equal %w[save save], json['data'].map { |r| r['kind'] }
    oldest = json['data'].last['id']
    assert_equal 'editor@example.com', json['data'].last['user']['email']

    get "/admin/posts/#{@post.id}/revisions/#{oldest}.json"
    assert_equal 'one', json['data']['content']['blocks'][0]['data']['text']

    send_json :post, "/admin/posts/#{@post.id}/revisions/#{oldest}/restore.json", lock_version: lock
    assert_response :success
    assert_equal 'one', json['data']['content']['blocks'][0]['data']['text']
  end

  test 'preview link rotates' do
    old = @post.preview_token
    post "/admin/posts/#{@post.id}/preview_token.json"
    assert_response :success
    refute_equal old, @post.reload.preview_token
  end

  test 'uploads go to the media library; media and products search' do
    post '/admin/posts/uploads.json', params: { file: fixture_file_upload('test-image.png', 'image/png') }
    assert_response :success
    assert_equal 1, json['success']
    asset = ContentAsset.find(json['file']['asset_id'])
    assert_equal 'posts', asset.tag
    assert_match %r{\Ahttp://www\.example\.com/}, json['file']['url']

    post '/admin/posts/uploads.json'
    assert_response :unprocessable_entity
    assert_equal 0, json['success']

    get '/admin/posts/media.json'
    assert_includes json['data'].map { |a| a['asset_id'] }, asset.id

    get '/admin/posts/products.json', params: { q: 'zz-nothing' }
    assert_response :success
    assert_equal [], json['data']
  end

  test 'delete removes the post and its history' do
    send_json :patch, "/admin/posts/#{@post.id}.json", post: { content: blocks('x') }, lock_version: @post.lock_version
    delete "/admin/posts/#{@post.id}"
    assert_redirected_to '/admin/posts'
    refute Post.exists?(@post.id)
    assert_equal 0, PostRevision.where(post_id: @post.id).count
  end

  test 'customers are kept out' do
    Warden.test_reset!
    customer = create(:user)
    login_as(customer, scope: :spree_user)

    get "/admin/posts/#{@post.id}.json", headers: { 'ACCEPT' => 'application/json' }
    assert_includes [401, 403], response.status
  end
end
