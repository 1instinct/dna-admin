require 'test_helper'

class PostTest < ActiveSupport::TestCase
  def paragraph(text = 'Hello there')
    { 'blocks' => [{ 'type' => 'paragraph', 'data' => { 'text' => text } }] }
  end

  test 'a new draft needs nothing and gets a preview token' do
    post = Post.create!

    assert_equal 'draft', post.status
    assert_nil post.slug
    assert_equal Posts::Blocks.empty, post.content
    assert post.preview_token.length >= 24
  end

  test 'the slug follows the title until one is typed, and stays unique' do
    first = Post.create!(title: 'Spring  Clean-up Day!')
    assert_equal 'spring-clean-up-day', first.slug
    assert_equal 'Spring Clean-up Day!', first.title

    second = Post.create!(title: 'Spring clean-up day')
    assert_equal 'spring-clean-up-day-2', second.slug

    second.update!(title: 'Renamed')
    assert_equal 'spring-clean-up-day-2', second.slug, 'a slug, once set, is kept'

    second.update!(slug: '')
    assert_equal 'renamed', second.slug

    refute Post.new(title: 'x', slug: 'Not A Slug!').valid?
    refute Post.new(title: 'x', slug: first.slug).valid?
  end

  test 'content is normalised, counted, and its problems are validation errors' do
    post = Post.create!(title: 'Words', content: paragraph('One <script>two</script> three'))
    assert_equal 'One two three', post.blocks.first['data']['text']
    assert_equal 3, post.word_count
    assert_equal 1, post.reading_minutes

    post.content = { 'blocks' => [{ 'type' => 'mystery' }] }
    refute post.valid?
    assert_includes post.errors[:content], 'Block 1 has an unknown type "mystery".'
  end

  test 'publishing needs a title and content, and sets the date' do
    post = Post.new(status: 'published')
    refute post.valid?
    assert_includes post.errors[:title], "can't be blank when the post is published"
    assert_includes post.errors[:content], "can't be empty when the post is published"

    post = Post.create!(title: 'Out now', content: paragraph, status: 'published')
    assert post.published_at <= Time.current
    assert post.live?
  end

  test 'live, scheduled, drafts and archived' do
    live = Post.create!(title: 'Live', content: paragraph, status: 'published', published_at: 1.hour.ago)
    scheduled = Post.create!(title: 'Later', content: paragraph, status: 'published', published_at: 1.day.from_now)
    draft = Post.create!(title: 'Draft')
    archived = Post.create!(title: 'Old', status: 'archived')

    assert_equal [live], Post.live.to_a
    assert_equal [scheduled], Post.scheduled.to_a
    assert_equal [draft], Post.drafts.to_a
    assert_equal [archived], Post.archived.to_a
    assert_equal 'scheduled', scheduled.display_status
    assert_equal 'published', live.display_status

    travel 2.days do
      assert_equal [scheduled, live], Post.live.recent.to_a, 'a scheduled post goes live by itself'
    end
  end

  test 'tags are trimmed, lowercased and unique; search and tag scopes' do
    post = Post.create!(title: 'Cleanup', tags: ['Events', ' events', 'news, Volunteers', ''], content: paragraph('Bring gloves'))
    Post.create!(title: 'Other', tags: ['news'])

    assert_equal %w[events news volunteers], post.tags
    assert_equal [post], Post.tagged('Events').to_a
    assert_equal [post], Post.search_text('gloves').to_a
    assert_equal %w[events news volunteers], Post.all_tags
    assert_equal %w[news], Post.where(title: 'Other').all_tags
  end

  test 'the summary is the excerpt or the first paragraph' do
    post = Post.create!(title: 'A', content: paragraph('First paragraph text.'))
    assert_equal 'First paragraph text.', post.summary

    post.update!(excerpt: 'Hand written')
    assert_equal 'Hand written', post.summary
  end
end
