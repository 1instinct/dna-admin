module Posts
  # The block document a post stores in posts.content:
  #
  #   { "version" => 1, "blocks" => [{ "id" => "a1b2", "type" => "paragraph", "data" => {...} }] }
  #
  # Every client (the admin editor, the native app, an import) sends blocks in this shape, and every
  # renderer (the storefront, the app) reads it, so this file is the contract. .normalize keeps
  # the known keys of each type, sanitises inline HTML down to INLINE_TAGS, checks links and embed
  # hosts, and reports what it had to refuse. Unknown types are refused, not dropped, so an editor
  # never loses a block silently.
  #
  # Types and their data:
  #   paragraph  text (inline HTML)
  #   heading    text (inline), level 2..4
  #   list       style ordered | unordered, items [inline]
  #   quote      text (inline), caption (inline)
  #   image      url, asset_id, alt, caption (inline), width normal | wide | full
  #   gallery    images [{ url, asset_id, alt, caption }], columns 2..4
  #   embed      service, source (the page URL), embed (the iframe URL, on EMBED_HOSTS), width, height, caption
  #   code       code (plain text), language
  #   divider    (no data)
  #   callout    title (inline), message (inline), tone info | success | warning | danger
  #   table      with_headings, content [[inline]]
  #   button     text, url, style primary | secondary
  #   product    slug (a Spree product the storefront shows as a card)
  module Blocks
    VERSION = 1
    MAX_BLOCKS = 2000
    MAX_TEXT = 20_000

    INLINE_TAGS = %w[a b strong i em u s code mark br sup sub].freeze
    INLINE_ATTRIBUTES = %w[href].freeze

    TYPES = %w[paragraph heading list quote image gallery embed code divider callout table button product].freeze

    # Hosts an embed iframe may load. A fork adds its own with Posts::Blocks::EMBED_HOSTS << 'host'.
    EMBED_HOSTS = %w[
      www.youtube.com www.youtube-nocookie.com player.vimeo.com w.soundcloud.com open.spotify.com
      codepen.io www.google.com maps.google.com
    ]

    # Links and image URLs: absolute http(s), mailto, or a site-relative path.
    SAFE_URL = %r{\A(?:https?://[^\s]+|mailto:[^\s]+|/(?!/)[^\s]*|#[^\s]*)\z}i.freeze

    class Invalid < StandardError
      attr_reader :errors

      def initialize(errors)
        @errors = errors
        super(errors.join(' '))
      end
    end

    module_function

    def empty
      { 'version' => VERSION, 'blocks' => [] }
    end

    # Returns [document, errors]. The document holds every block that could be kept.
    def normalize(raw)
      raw = parse(raw)
      blocks = raw.is_a?(Hash) ? (raw['blocks'] || raw[:blocks]) : raw
      errors = []
      return [empty, ['Content must be a list of blocks.']] unless blocks.nil? || blocks.is_a?(Array)

      blocks = Array(blocks)
      if blocks.size > MAX_BLOCKS
        errors << "A post can hold at most #{MAX_BLOCKS} blocks."
        blocks = blocks.first(MAX_BLOCKS)
      end

      ids = {}
      kept = blocks.each_with_index.filter_map do |block, index|
        block = block.to_unsafe_h if block.respond_to?(:to_unsafe_h)
        unless block.is_a?(Hash)
          errors << "Block #{index + 1} is not a block."
          next
        end
        block = block.deep_stringify_keys
        type = block['type'].to_s
        unless TYPES.include?(type)
          errors << "Block #{index + 1} has an unknown type \"#{type}\"."
          next
        end
        data = block['data'].is_a?(Hash) ? block['data'] : {}
        clean, problems = send("#{type}_data", data)
        problems.each { |p| errors << "Block #{index + 1} (#{type}): #{p}" }
        next unless clean

        id = block['id'].to_s[/\A[A-Za-z0-9_-]{1,64}\z/] || SecureRandom.alphanumeric(10)
        id = SecureRandom.alphanumeric(10) if ids[id]
        ids[id] = true
        { 'id' => id, 'type' => type, 'data' => clean }
      end

      [{ 'version' => VERSION, 'blocks' => kept }, errors]
    end

    def normalize!(raw)
      document, errors = normalize(raw)
      raise Invalid, errors if errors.any?

      document
    end

    # Plain text of the whole document, for word counts, search and excerpts.
    def plain_text(document)
      Array(document && document['blocks']).flat_map { |b| texts_of(b) }.map { |t| strip(t) }.reject(&:blank?).join("\n\n")
    end

    def word_count(document)
      plain_text(document).scan(/[[:alnum:]][[:alnum:]'’-]*/).size
    end

    # The first paragraph's text, cut at a word boundary.
    def excerpt(document, length: 200)
      first = Array(document && document['blocks']).find { |b| b['type'] == 'paragraph' && strip(b.dig('data', 'text')).present? }
      return nil unless first

      strip(first.dig('data', 'text')).truncate(length, separator: ' ')
    end

    # ContentAsset ids the document points at (images and galleries).
    def asset_ids(document)
      Array(document && document['blocks']).flat_map do |b|
        case b['type']
        when 'image' then [b.dig('data', 'asset_id')]
        when 'gallery' then Array(b.dig('data', 'images')).map { |i| i['asset_id'] }
        else []
        end
      end.compact.uniq
    end

    # --- per type --------------------------------------------------------------------------------

    def paragraph_data(data)
      [{ 'text' => inline(data['text']) }, []]
    end

    def heading_data(data)
      level = data['level'].to_i
      level = 2 unless (2..4).cover?(level)
      [{ 'text' => inline(data['text']), 'level' => level }, []]
    end

    def list_data(data)
      style = data['style'] == 'ordered' ? 'ordered' : 'unordered'
      items = Array(data['items']).map { |item| inline(item.is_a?(Hash) ? item['content'] : item) }
      [{ 'style' => style, 'items' => items }, []]
    end

    def quote_data(data)
      [{ 'text' => inline(data['text']), 'caption' => inline(data['caption']) }, []]
    end

    def image_data(data)
      image, problems = image_ref(data)
      return [nil, problems] unless image

      width = %w[normal wide full].include?(data['width']) ? data['width'] : 'normal'
      [image.merge('caption' => inline(data['caption']), 'width' => width), problems]
    end

    def gallery_data(data)
      problems = []
      images = Array(data['images']).filter_map do |img|
        next unless img.is_a?(Hash)

        ref, p = image_ref(img.stringify_keys)
        problems.concat(p)
        ref&.merge('caption' => inline(img['caption'] || img[:caption]))
      end
      columns = data['columns'].to_i
      columns = 3 unless (2..4).cover?(columns)
      [{ 'images' => images, 'columns' => columns }, problems]
    end

    def embed_data(data)
      embed = data['embed'].to_s.strip
      uri = safe_uri(embed)
      unless uri && uri.scheme == 'https' && EMBED_HOSTS.include?(uri.host)
        return [nil, ["embeds from #{uri&.host || 'that address'} aren't allowed."]]
      end

      source = data['source'].to_s.strip
      clean = {
        'service' => data['service'].to_s[/\A[a-z0-9_-]{1,40}\z/i].to_s,
        'source' => source.match?(SAFE_URL) ? source : '',
        'embed' => embed,
        'width' => positive_int(data['width']),
        'height' => positive_int(data['height']),
        'caption' => inline(data['caption'])
      }
      [clean, []]
    end

    def code_data(data)
      [{ 'code' => data['code'].to_s.first(MAX_TEXT), 'language' => data['language'].to_s[/\A[a-z0-9+#_-]{1,30}\z/i].to_s }, []]
    end

    def divider_data(_data)
      [{}, []]
    end

    def callout_data(data)
      tone = %w[info success warning danger].include?(data['tone']) ? data['tone'] : 'info'
      [{ 'title' => inline(data['title']), 'message' => inline(data['message']), 'tone' => tone }, []]
    end

    def table_data(data)
      rows = Array(data['content']).first(200).map { |row| Array(row).first(20).map { |cell| inline(cell) } }
      [{ 'with_headings' => truthy(data['with_headings'] || data['withHeadings']), 'content' => rows }, []]
    end

    def button_data(data)
      url = data['url'].to_s.strip
      return [nil, ['the button needs a link starting with http://, https://, mailto: or /.']] unless url.match?(SAFE_URL)

      style = data['style'] == 'secondary' ? 'secondary' : 'primary'
      [{ 'text' => strip(data['text']).first(120), 'url' => url, 'style' => style }, []]
    end

    def product_data(data)
      slug = data['slug'].to_s.strip[/\A[a-z0-9][a-z0-9_-]{0,254}\z/i]
      return [nil, ['pick a product.']] unless slug

      [{ 'slug' => slug }, []]
    end

    # --- helpers ---------------------------------------------------------------------------------

    def parse(raw)
      return raw.to_unsafe_h if raw.respond_to?(:to_unsafe_h)
      return raw unless raw.is_a?(String)

      JSON.parse(raw)
    rescue JSON::ParserError
      nil
    end

    def image_ref(data)
      url = data['url'].to_s.strip
      asset_id = positive_int(data['asset_id'])
      return [nil, ['the image needs a URL starting with http://, https:// or /.']] if url.blank? || !url.match?(SAFE_URL) || url.start_with?('mailto:', '#')

      [{ 'url' => url, 'asset_id' => asset_id, 'alt' => strip(data['alt']).first(255) }, []]
    end

    def inline(html)
      html = html.to_s.first(MAX_TEXT)
      return '' if html.blank?

      sanitized = sanitizer.sanitize(html, tags: INLINE_TAGS, attributes: INLINE_ATTRIBUTES)
      # The safe list keeps href but not its scheme rules for mailto and paths; drop anything else.
      sanitized.gsub(/<a\b[^>]*>/i) do |tag|
        href = tag[/href="([^"]*)"/i, 1]
        href && CGI.unescapeHTML(href).match?(SAFE_URL) ? %(<a href="#{href}">) : '<a>'
      end.gsub(/&nbsp;|\u00A0/, ' ').strip
    end

    def strip(html)
      text = Rails::Html::FullSanitizer.new.sanitize(html.to_s.gsub(/<br\s*\/?>/i, ' ')).to_s
      CGI.unescapeHTML(text).gsub(/[[:space:]]+/, ' ').strip
    end

    def texts_of(block)
      data = block['data'] || {}
      case block['type']
      when 'paragraph', 'heading' then [data['text']]
      when 'list' then Array(data['items'])
      when 'quote' then [data['text'], data['caption']]
      when 'callout' then [data['title'], data['message']]
      when 'table' then Array(data['content']).flatten
      when 'image', 'embed' then [data['caption']]
      when 'gallery' then Array(data['images']).map { |i| i['caption'] }
      else []
      end
    end

    def safe_uri(value)
      URI.parse(value)
    rescue URI::InvalidURIError
      nil
    end

    def positive_int(value)
      int = Integer(value, exception: false) || (value.is_a?(Float) ? value.to_i : nil)
      int&.positive? ? int : nil
    end

    def truthy(value)
      ActiveModel::Type::Boolean.new.cast(value) == true
    end

    def sanitizer
      @sanitizer ||= Rails::Html::SafeListSanitizer.new
    end
  end
end
