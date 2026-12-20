module Posts
  # A post as JSON. #summary is a list entry, #full the storefront's post page, #editor what the
  # block editor and the native app edit (with status, lock_version and the private preview link).
  class Presenter
    STOREFRONT_PATH = '/blog'.freeze

    def initialize(post, base_url: nil)
      @post = post
      @base_url = base_url
    end

    def summary
      {
        id: post.id,
        title: post.title,
        slug: post.slug,
        excerpt: post.summary,
        published_at: post.published_at&.iso8601,
        updated_at: post.updated_at&.iso8601,
        tags: post.tags,
        author: author,
        featured_image: featured_image,
        reading_minutes: post.reading_minutes,
        word_count: post.word_count
      }
    end

    def full
      summary.merge(
        content: post.content,
        meta_title: post.meta_title.presence || post.title,
        meta_description: post.meta_description.presence || post.summary
      )
    end

    def editor
      full.merge(
        excerpt: post.excerpt,
        meta_title: post.meta_title,
        meta_description: post.meta_description,
        status: post.status,
        display_status: post.display_status,
        author_id: post.author_id,
        featured_asset_id: post.featured_asset_id,
        lock_version: post.lock_version,
        created_at: post.created_at&.iso8601,
        preview_url: preview_url,
        live_url: post.live? ? storefront_url(post.slug) : nil
      )
    end

    # SITE_URL is the storefront; nil when it isn't set.
    def self.storefront_base
      value = ENV['SITE_URL'].to_s.strip.chomp('/')
      value.match?(%r{\Ahttps?://}i) ? value + (ENV['POSTS_STOREFRONT_PATH'].presence || STOREFRONT_PATH) : nil
    end

    private

    attr_reader :post

    # The author's public profile name and handle; never the email.
    def author
      user = post.author
      return nil unless user

      profile = Spree::UserProfile.find_by(user_id: user.id, hidden_at: nil) if defined?(Spree::UserProfile)
      { id: user.id, name: profile&.name.presence, handle: profile&.handle.presence }
    end

    def featured_image
      asset = post.featured_asset
      return nil unless asset&.file&.attached?

      {
        id: asset.id,
        alt: asset.alt_text.to_s,
        url: absolute(asset.original_url),
        large_url: absolute(asset.variant_url(:xl)),
        widescreen_url: absolute(asset.variant_url(:widescreen))
      }
    end

    def preview_url
      storefront_url(post.slug.presence || 'preview', preview: post.preview_token)
    end

    def storefront_url(slug, preview: nil)
      base = self.class.storefront_base
      return nil unless base && slug

      url = "#{base}/#{slug}"
      preview ? "#{url}?preview=#{CGI.escape(preview)}" : url
    end

    def absolute(path)
      return nil if path.blank?
      return path if path.start_with?('http') || @base_url.blank?

      "#{@base_url}#{path}"
    end
  end
end
