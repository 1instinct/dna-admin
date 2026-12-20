require 'test_helper'

class Posts::EditorTest < ActiveSupport::TestCase
  setup do
    @user = create(:user)
    @other = create(:user)
    @post = Posts::Editor.create!(user: @user, attributes: { title: 'Draft one' })
  end

  def content(text)
    { 'blocks' => [{ 'type' => 'paragraph', 'data' => { 'text' => text } }] }
  end

  def editor(user = @user)
    Posts::Editor.new(@post, user: user)
  end

  test 'create makes a draft owned by the editor' do
    assert_equal @user, @post.author
    assert_equal 'draft', @post.status
    assert_equal 'draft-one', @post.slug
  end

  test 'autosave writes a draft in place without a revision' do
    assert_equal :post, editor.autosave!({ content: content('Typing') }, lock_version: @post.lock_version)

    assert_equal 'Typing', @post.reload.blocks.first['data']['text']
    assert_equal 0, @post.revisions.count
  end

  test 'a stale lock_version is a conflict and writes nothing' do
    stale = @post.lock_version
    Posts::Editor.new(Post.find(@post.id), user: @other).save!({ title: 'Theirs' }, lock_version: stale)

    error = assert_raises(Posts::Editor::Conflict) do
      editor.save!({ title: 'Mine' }, lock_version: stale)
    end
    assert_equal 'Theirs', error.post.title
    assert_equal 'Theirs', @post.reload.title
  end

  test 'save records a revision; publish publishes and records one' do
    editor.save!({ content: content('First') }, lock_version: @post.lock_version)
    editor.publish!({ content: content('Second') }, lock_version: @post.lock_version)

    assert @post.reload.live?
    assert_equal %w[publish save], @post.revisions.map(&:kind)
    assert_equal 'Second', @post.revisions.first.content['blocks'].first['data']['text']
  end

  test 'publish with a future date schedules' do
    at = 3.days.from_now.change(usec: 0)
    editor.publish!({ content: content('Soon') }, lock_version: @post.lock_version, published_at: at.iso8601)

    assert @post.reload.scheduled?
    assert_equal at, @post.published_at
    assert_raises(Posts::Editor::Invalid) { editor.publish!({}, lock_version: @post.lock_version, published_at: 'not a date') }
  end

  test 'publishing an incomplete post is invalid and changes nothing' do
    error = assert_raises(Posts::Editor::Invalid) { editor.publish!({ title: '' }, lock_version: @post.lock_version) }

    assert_includes error.errors, "Title can't be blank when the post is published"
    assert_equal 'draft', @post.reload.status
    assert_equal 'Draft one', @post.title
  end

  test 'autosave on a published post keeps the live content and keeps one autosave per editor' do
    editor.publish!({ content: content('Live text') }, lock_version: @post.lock_version)

    assert_equal :revision, editor.autosave!({ content: content('Work in progress') }, lock_version: 0)
    assert_equal :revision, editor.autosave!({ content: content('More progress') }, lock_version: 0)
    Posts::Editor.new(@post, user: @other).autosave!({ content: content('Theirs') }, lock_version: 0)

    assert_equal 'Live text', @post.reload.blocks.first['data']['text']
    assert_equal 2, @post.revisions.autosaves.count
    travel 1.second do
      pending = editor.pending_autosave
      assert_equal 'More progress', pending.content['blocks'].first['data']['text']
    end

    editor.publish!({ content: content('Updated') }, lock_version: @post.lock_version)
    assert_equal 1, @post.revisions.autosaves.count, "publishing clears the publisher's autosave only"
  end

  test 'restore copies a revision back and records it' do
    editor.save!({ title: 'Old title', content: content('Old') }, lock_version: @post.lock_version)
    old = @post.revisions.first
    editor.save!({ title: 'New title', content: content('New') }, lock_version: @post.lock_version)

    editor.restore!(old, lock_version: @post.lock_version)

    assert_equal 'Old title', @post.reload.title
    assert_equal 'Old', @post.blocks.first['data']['text']
    assert_equal 'restore', @post.revisions.first.kind
  end

  test 'unpublish returns to draft; history is capped' do
    editor.publish!({ content: content('x') }, lock_version: @post.lock_version)
    editor.unpublish!(lock_version: @post.lock_version)
    assert_equal 'draft', @post.reload.status

    stub_const_max(3) do
      5.times { |i| editor.save!({ content: content("v#{i}") }, lock_version: @post.lock_version) }
      assert_equal 3, @post.revisions.history.count
      assert_equal 'v4', @post.revisions.first.content['blocks'].first['data']['text']
    end
  end

  test 'clean keeps the editable attributes only' do
    attrs = Posts::Editor.clean(title: 'T', status: 'published', preview_token: 'x', tags: 'a, b', featured_asset_id: '')

    assert_equal({ title: 'T', tags: ['a', ' b'], featured_asset_id: nil }, attrs)
  end

  private

  def stub_const_max(value)
    original = Post::MAX_REVISIONS
    Post.send(:remove_const, :MAX_REVISIONS)
    Post.const_set(:MAX_REVISIONS, value)
    yield
  ensure
    Post.send(:remove_const, :MAX_REVISIONS)
    Post.const_set(:MAX_REVISIONS, original)
  end
end
