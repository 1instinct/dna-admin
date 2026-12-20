require 'test_helper'

# Posts::Blocks: the block document contract every editor writes and every renderer reads.
class Posts::BlocksTest < ActiveSupport::TestCase
  def normalize(blocks)
    Posts::Blocks.normalize('version' => 1, 'blocks' => blocks)
  end

  test 'keeps known blocks and their known keys, and gives each an id' do
    doc, errors = normalize([
      { type: 'paragraph', data: { text: 'Hello <b>world</b>', extra: 'x' } },
      { id: 'h1', type: 'heading', data: { text: 'Title', level: 3 } },
      { type: 'divider', data: { anything: true } }
    ])

    assert_empty errors
    assert_equal %w[paragraph heading divider], doc['blocks'].map { |b| b['type'] }
    assert_equal({ 'text' => 'Hello <b>world</b>' }, doc['blocks'][0]['data'])
    assert_equal 'h1', doc['blocks'][1]['id']
    assert_match(/\A[A-Za-z0-9]{10}\z/, doc['blocks'][0]['id'])
    assert_equal({}, doc['blocks'][2]['data'])
    assert_equal 1, doc['version']
  end

  test 'inline HTML is cut down to the safe tags and safe links' do
    doc, = normalize([{ type: 'paragraph', data: {
      text: '<script>alert(1)</script><a href="javascript:alert(1)" onclick="x()">bad</a> ' \
            '<a href="https://example.com/a?b=1&amp;c=2" class="x">good</a> <a href="/about">local</a> ' \
            '<span style="color:red">plain</span> <mark class="cdx-marker">marked</mark><img src=x onerror=alert(1)>'
    } }])
    text = doc['blocks'][0]['data']['text']

    refute_includes text, '<script'
    refute_includes text, 'javascript:'
    refute_includes text, 'onclick'
    refute_includes text, '<img'
    refute_includes text, 'class='
    refute_includes text, '<span'
    assert_includes text, '<a href="https://example.com/a?b=1&amp;c=2">good</a>'
    assert_includes text, '<a href="/about">local</a>'
    assert_includes text, '<mark>marked</mark>'
    assert_includes text, 'plain'
  end

  test 'an unknown type is refused, not dropped silently' do
    doc, errors = normalize([{ type: 'paragraph', data: { text: 'a' } }, { type: 'raw_html', data: { html: '<p>' } }])

    assert_equal 1, doc['blocks'].size
    assert_equal ['Block 2 has an unknown type "raw_html".'], errors
  end

  test 'headings stay between levels 2 and 4' do
    doc, = normalize([{ type: 'heading', data: { text: 'a', level: 1 } }, { type: 'heading', data: { text: 'b', level: '4' } }])

    assert_equal [2, 4], doc['blocks'].map { |b| b['data']['level'] }
  end

  test 'lists accept plain items and nested Editor.js items' do
    doc, = normalize([
      { type: 'list', data: { style: 'ordered', items: ['One', '<i>Two</i>'] } },
      { type: 'list', data: { style: 'checklist', items: [{ content: 'Three', items: [] }] } }
    ])

    assert_equal({ 'style' => 'ordered', 'items' => ['One', '<i>Two</i>'] }, doc['blocks'][0]['data'])
    assert_equal({ 'style' => 'unordered', 'items' => ['Three'] }, doc['blocks'][1]['data'])
  end

  test 'images need a safe URL; width and alt are normalised' do
    doc, errors = normalize([
      { type: 'image', data: { url: 'https://cdn.example.com/a.png', asset_id: '7', alt: '<b>A</b> cat', caption: 'Hi', width: 'huge' } },
      { type: 'image', data: { url: 'javascript:alert(1)' } },
      { type: 'gallery', data: { images: [{ url: '/rails/active_storage/x.png', alt: 'x' }, { url: 'data:image/png;base64,AAA' }], columns: 9 } }
    ])

    assert_equal({ 'url' => 'https://cdn.example.com/a.png', 'asset_id' => 7, 'alt' => 'A cat', 'caption' => 'Hi', 'width' => 'normal' },
                 doc['blocks'][0]['data'])
    assert_equal %w[image gallery], doc['blocks'].map { |b| b['type'] }
    assert_equal ['/rails/active_storage/x.png'], doc['blocks'][1]['data']['images'].map { |i| i['url'] }
    assert_equal 3, doc['blocks'][1]['data']['columns']
    assert_equal 2, errors.size
  end

  test 'embeds only load from the allowed hosts over https' do
    doc, errors = normalize([
      { type: 'embed', data: { service: 'youtube', source: 'https://www.youtube.com/watch?v=abc', embed: 'https://www.youtube.com/embed/abc', width: 580, height: 320 } },
      { type: 'embed', data: { service: 'evil', embed: 'https://evil.example.com/frame' } },
      { type: 'embed', data: { service: 'youtube', embed: 'http://www.youtube.com/embed/abc' } }
    ])

    assert_equal 1, doc['blocks'].size
    assert_equal 'https://www.youtube.com/embed/abc', doc['blocks'][0]['data']['embed']
    assert_equal 580, doc['blocks'][0]['data']['width']
    assert_equal 2, errors.size
  end

  test 'buttons need a safe link and products a slug' do
    doc, errors = normalize([
      { type: 'button', data: { text: '<b>Donate</b>', url: 'https://example.com/donate', style: 'loud' } },
      { type: 'button', data: { text: 'Bad', url: 'javascript:void(0)' } },
      { type: 'product', data: { slug: 'tote-bag' } },
      { type: 'product', data: { slug: '' } }
    ])

    assert_equal({ 'text' => 'Donate', 'url' => 'https://example.com/donate', 'style' => 'primary' }, doc['blocks'][0]['data'])
    assert_equal({ 'slug' => 'tote-bag' }, doc['blocks'][1]['data'])
    assert_equal 2, errors.size
  end

  test 'code keeps its text as is; tables and callouts are sanitised' do
    doc, = normalize([
      { type: 'code', data: { code: '<script>x</script>', language: 'html' } },
      { type: 'table', data: { withHeadings: true, content: [['<b>A</b>', '<script>B</script>']] } },
      { type: 'callout', data: { title: 'Note', message: '<em>Be</em> careful', tone: 'nope' } },
      { type: 'quote', data: { text: 'Words', caption: 'Someone' } }
    ])

    assert_equal '<script>x</script>', doc['blocks'][0]['data']['code']
    assert_equal({ 'with_headings' => true, 'content' => [['<b>A</b>', 'B']] }, doc['blocks'][1]['data'])
    assert_equal({ 'title' => 'Note', 'message' => '<em>Be</em> careful', 'tone' => 'info' }, doc['blocks'][2]['data'])
    assert_equal({ 'text' => 'Words', 'caption' => 'Someone' }, doc['blocks'][3]['data'])
  end

  test 'accepts a bare list of blocks or a JSON string; anything else is an error' do
    doc, errors = Posts::Blocks.normalize([{ type: 'paragraph', data: { text: 'a' } }])
    assert_empty errors
    assert_equal 1, doc['blocks'].size

    doc, = Posts::Blocks.normalize('{"blocks":[{"type":"divider"}]}')
    assert_equal 'divider', doc['blocks'][0]['type']

    doc, errors = Posts::Blocks.normalize('blocks' => 'nope')
    assert_equal [], doc['blocks']
    assert_equal ['Content must be a list of blocks.'], errors

    assert_raises(Posts::Blocks::Invalid) { Posts::Blocks.normalize!([{ type: 'nope' }]) }
  end

  test 'duplicate ids are replaced' do
    doc, = normalize([{ id: 'same', type: 'divider' }, { id: 'same', type: 'divider' }])

    assert_equal 2, doc['blocks'].map { |b| b['id'] }.uniq.size
  end

  test 'plain text, word count, excerpt and asset ids' do
    doc, = normalize([
      { type: 'heading', data: { text: 'Big news' } },
      { type: 'paragraph', data: { text: 'The park&nbsp;is <b>cleaner</b> today.' } },
      { type: 'list', data: { items: %w[one two] } },
      { type: 'image', data: { url: '/a.png', asset_id: 3, caption: 'A sunset' } },
      { type: 'gallery', data: { images: [{ url: '/b.png', asset_id: 4 }, { url: '/c.png', asset_id: 3 }] } }
    ])

    assert_equal "Big news\n\nThe park is cleaner today.\n\none\n\ntwo\n\nA sunset", Posts::Blocks.plain_text(doc)
    assert_equal 11, Posts::Blocks.word_count(doc)
    assert_equal 'The park is cleaner today.', Posts::Blocks.excerpt(doc)
    assert_equal [3, 4], Posts::Blocks.asset_ids(doc)
  end
end
