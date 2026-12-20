# A published sample post that uses every block type, to show off the block editor
# (/admin/posts, the native admin app) and the storefront's /blog. Run again, it leaves an
# existing post with the same slug alone. Forks can replace it with their own first post.
puts 'Creating the sample post...'

sample_slug = 'welcome-to-the-block-editor'

if Post.exists?(slug: sample_slug)
  puts '  already there, skipped'
else
  photo = lambda do |id, alt, caption = ''|
    { 'url' => "https://picsum.photos/id/#{id}/1600/1000", 'alt' => alt, 'caption' => caption }
  end
  block = ->(id, type, data) { { 'id' => id, 'type' => type, 'data' => data } }
  product = Spree::Product.respond_to?(:available) ? Spree::Product.available.order(:id).first : Spree::Product.order(:id).first

  blocks = [
    block.call('intro01', 'paragraph', 'text' =>
      'Posts are written in <b>blocks</b>: paragraphs, headings, photos, embeds and more, each ' \
      'one moved, styled or swapped on its own. This post uses every one of them, so you can ' \
      'open it in the editor and see how it is put together.'),
    block.call('intro02', 'paragraph', 'text' =>
      'Text can be <b>bold</b>, <i>italic</i>, <u>underlined</u>, <s>struck through</s>, ' \
      '<mark>highlighted</mark> or <code>inline code</code>, with ' \
      '<a href="https://example.com">links</a>, line breaks<br>and footnote marks<sup>1</sup>.'),
    block.call('callout1', 'callout', 'title' => 'Try it',
                                      'message' => 'Open <b>Posts</b> in the admin, pick this post and drag any block by its handle to move it.',
                                      'tone' => 'info'),

    block.call('head0201', 'heading', 'text' => 'Writing', 'level' => 2),
    block.call('para0201', 'paragraph', 'text' =>
      'Press Return to start a new paragraph, or type <code>/</code> on an empty line to pick ' \
      'any block. Drafts save as you type, and every save and publish is kept in the history.'),
    block.call('head0301', 'heading', 'text' => 'Lists', 'level' => 3),
    block.call('list0001', 'list', 'style' => 'unordered', 'items' => [
                 'Bulleted lists for <b>loose</b> collections',
                 'Numbered lists for steps',
                 'Inline formatting works in items too'
               ]),
    block.call('list0002', 'list', 'style' => 'ordered', 'items' => [
                 'Write a draft',
                 'Preview it with the private link',
                 'Publish now, or set a date to schedule it'
               ]),
    block.call('head0401', 'heading', 'text' => 'Quotes', 'level' => 4),
    block.call('quote001', 'quote', 'text' => 'The best way to learn an editor is to take a finished piece apart.',
                                     'caption' => 'Someone who reads manuals last'),

    block.call('head0202', 'heading', 'text' => 'Media', 'level' => 2),
    block.call('image001', 'image', photo.call(1015, 'A river winding through a mountain valley',
                                               'Images can be <i>normal</i>, wide or full width.').merge('width' => 'wide')),
    block.call('gallery1', 'gallery', 'columns' => 3, 'images' => [
                 photo.call(1018, 'Mountains above a misty forest', 'Morning'),
                 photo.call(1036, 'A snowy forest at dusk', 'Winter'),
                 photo.call(1043, 'A rocky coastline', 'Coast')
               ]),
    block.call('embed001', 'embed', 'service' => 'youtube',
                                     'source' => 'https://www.youtube.com/watch?v=aqz-KE-bpKQ',
                                     'embed' => 'https://www.youtube.com/embed/aqz-KE-bpKQ',
                                     'width' => 580, 'height' => 320,
                                     'caption' => 'Videos, songs, maps and pens embed from their links.'),

    block.call('head0203', 'heading', 'text' => 'Structure', 'level' => 2),
    block.call('table001', 'table', 'with_headings' => true, 'content' => [
                 ['Block', 'Good for', 'Options'],
                 ['Callout', 'Tips and warnings', 'Info, success, warning, danger'],
                 ['Table', 'Comparisons', 'Heading row'],
                 ['Button', 'A next step', 'Filled or outline']
               ]),
    block.call('code0001', 'code', 'language' => 'bash',
                                    'code' => "curl https://example.com/api/v1/posts\ncurl https://example.com/api/v1/posts/#{sample_slug}"),
    block.call('callout2', 'callout', 'title' => 'Published', 'message' => 'Live posts appear on the blog and in the API.', 'tone' => 'success'),
    block.call('callout3', 'callout', 'title' => 'Heads up', 'message' => 'Unpublishing takes a post off the site straight away.', 'tone' => 'warning'),
    block.call('callout4', 'callout', 'title' => 'Careful', 'message' => 'Deleting a post removes its history too.', 'tone' => 'danger'),
    block.call('divider1', 'divider', {}),
    product && block.call('product1', 'product', 'slug' => product.slug),
    block.call('button01', 'button', 'text' => 'Read more posts', 'url' => '/blog', 'style' => 'primary'),
    block.call('button02', 'button', 'text' => 'Get in touch', 'url' => 'mailto:hello@example.com', 'style' => 'secondary')
  ].compact

  author = Spree.user_class.respond_to?(:admin) ? Spree.user_class.admin.order(:id).first : nil
  post = Post.new(
    title: 'Welcome to the block editor',
    slug: sample_slug,
    excerpt: 'A tour of every block: text, headings, lists, quotes, photos, galleries, embeds, tables, code, callouts, buttons and products.',
    content: { 'version' => 1, 'blocks' => blocks },
    tags: %w[guide editor],
    status: 'published',
    published_at: Time.current,
    author: author,
    meta_title: 'Welcome to the block editor',
    meta_description: 'A sample post that shows every block the editor offers.'
  )

  cover = Rails.root.join('app/assets/images/background.jpg')
  if cover.exist?
    begin
      asset = ContentAsset.new(alt_text: 'Sample cover image', tag: 'posts')
      asset.file.attach(io: File.open(cover), filename: 'sample-post-cover.jpg', content_type: 'image/jpeg')
      post.featured_asset = asset if asset.save
    rescue StandardError => e
      # No file storage here (placeholder credentials): the post goes in without a cover.
      ContentAsset.where(id: asset.id).delete_all if asset&.persisted?
      puts "  no cover image (#{e.class})"
    end
  end

  if post.save
    puts "  created \"#{post.title}\" with #{blocks.size} blocks"
  else
    puts "  couldn't create it: #{post.errors.full_messages.to_sentence}"
  end
end
