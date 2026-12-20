require 'test_helper'

# GET /api/v1/posts and /api/v1/posts/:slug: live posts only, or one post by its preview link.
class PostsApiTest < ActionDispatch::IntegrationTest
  def content(text = 'Body text')
    { 'blocks' => [{ 'type' => 'paragraph', 'data' => { 'text' => text } }] }
  end

  def json
    JSON.parse(response.body)
  end

  setup do
    @author = create(:user, email: 'writer@example.com')
    @live = Post.create!(title: 'Live one', content: content('Live body'), status: 'published', published_at: 2.days.ago,
                         tags: %w[news], author: @author, excerpt: 'Short')
    @newer = Post.create!(title: 'Newer', content: content, status: 'published', published_at: 1.hour.ago, tags: %w[events])
    @scheduled = Post.create!(title: 'Later', content: content, status: 'published', published_at: 1.day.from_now)
    @draft = Post.create!(title: 'Secret draft', content: content)
  end

  test 'index lists live posts, newest first, with paging and tags' do
    get '/api/v1/posts'

    assert_response :success
    assert_equal %w[Newer Live\ one], json['data'].map { |p| p['title'] }
    assert_equal({ 'page' => 1, 'per_page' => 12, 'total_count' => 2, 'total_pages' => 1, 'tags' => %w[events news] }, json['meta'])
    first = json['data'].last
    assert_equal 'live-one', first['slug']
    assert_equal 'Short', first['excerpt']
    refute first.key?('content'), 'lists leave the blocks out'
    refute_includes response.body, 'preview_token'
    refute_includes response.body, @draft.preview_token
    refute_includes response.body, 'writer@example.com', 'the author email stays private'

    get '/api/v1/posts', params: { per_page: 1, page: 2 }
    assert_equal ['Live one'], json['data'].map { |p| p['title'] }
    assert_equal 2, json['meta']['total_pages']

    get '/api/v1/posts', params: { tag: 'events' }
    assert_equal ['Newer'], json['data'].map { |p| p['title'] }

    get '/api/v1/posts', params: { search: 'live body' }
    assert_equal ['Live one'], json['data'].map { |p| p['title'] }
  end

  test 'show returns a live post with its blocks and SEO fallbacks' do
    get "/api/v1/posts/#{@live.slug}"

    assert_response :success
    data = json['data']
    assert_equal 'Live body', data['content']['blocks'][0]['data']['text']
    assert_equal 'Live one', data['meta_title']
    assert_equal 'Short', data['meta_description']
    assert_equal false, data['preview']
    assert_equal @author.id, data['author']['id']
  end

  test 'show is 404 for drafts, scheduled and unknown posts' do
    [@draft.slug, @scheduled.slug, 'nope'].each do |slug|
      get "/api/v1/posts/#{slug}"
      assert_response :not_found
    end
  end

  test 'a preview link shows any post, uncached' do
    get "/api/v1/posts/anything?preview=#{@draft.preview_token}"

    assert_response :success
    assert_equal 'Secret draft', json['data']['title']
    assert_equal true, json['data']['preview']
    assert_includes response.headers['Cache-Control'], 'no-store'

    get '/api/v1/posts/anything?preview=wrong-token'
    assert_response :not_found
  end
end
