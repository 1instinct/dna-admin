module Posts
  # Every edit to a post goes through here, from the admin's block editor and from the native app,
  # so both keep the same history and conflict rules.
  #
  #   autosave  a draft is updated in place; a published post keeps its live content and the
  #             editor's changes go to that editor's one autosave revision instead
  #   save      updates the post and records a "save" revision
  #   publish   updates and publishes (a future published_at schedules it); records "publish"
  #   unpublish back to draft, content unchanged
  #   restore   copies a revision's title, excerpt and blocks back onto the post
  #
  # Changes carry the lock_version the editor last saw. If someone else saved in between, Conflict
  # is raised with the post as it is now, and nothing is written.
  class Editor
    ATTRIBUTES = %i[title slug excerpt content tags featured_asset_id meta_title meta_description author_id].freeze

    class Conflict < StandardError
      attr_reader :post

      def initialize(post)
        @post = post
        super('Someone else changed this post since you opened it.')
      end
    end

    class Invalid < StandardError
      attr_reader :errors

      def initialize(errors)
        @errors = errors
        super(errors.to_sentence)
      end
    end

    attr_reader :post, :user

    def initialize(post, user: nil)
      @post = post
      @user = user
    end

    def self.create!(user:, attributes: {})
      post = Post.new(author: user, status: 'draft')
      post.assign_attributes(clean(attributes))
      raise Invalid, post.errors.full_messages unless post.save

      post
    end

    # Returns :post when the post itself was written, :revision when only the autosave was.
    def autosave!(attributes, lock_version:)
      if post.status == 'published'
        revision = post.revisions.autosaves.find_or_initialize_by(user_id: user&.id)
        preview = post.dup
        preview.assign_attributes(self.class.clean(attributes))
        document, errors = Posts::Blocks.normalize(preview.content)
        raise Invalid, errors if errors.any?

        revision.update!(title: preview.title.to_s.squish, excerpt: preview.excerpt, content: document)
        :revision
      else
        write!(attributes, lock_version: lock_version)
        :post
      end
    end

    def save!(attributes, lock_version:)
      write!(attributes, lock_version: lock_version, revision: 'save')
    end

    def publish!(attributes, lock_version:, published_at: nil)
      at = parse_time(published_at)
      write!(attributes, lock_version: lock_version, revision: 'publish') do
        post.status = 'published'
        post.published_at = at if at
        post.published_at ||= Time.current
      end
    end

    def unpublish!(lock_version:)
      write!({}, lock_version: lock_version) { post.status = 'draft' }
    end

    def archive!(lock_version:)
      write!({}, lock_version: lock_version) { post.status = 'archived' }
    end

    def restore!(revision, lock_version:)
      write!({ title: revision.title, excerpt: revision.excerpt, content: revision.content },
             lock_version: lock_version, revision: 'restore')
    end

    # The newest autosave of this editor that is newer than the post, or nil.
    def pending_autosave
      revision = post.revisions.autosaves.find_by(user_id: user&.id)
      revision if revision && revision.updated_at > post.updated_at
    end

    def self.clean(attributes)
      attrs = (attributes.respond_to?(:to_unsafe_h) ? attributes.to_unsafe_h : attributes.to_h).symbolize_keys.slice(*ATTRIBUTES)
      attrs[:tags] = attrs[:tags].split(',') if attrs[:tags].is_a?(String)
      attrs[:content] = attrs[:content].to_unsafe_h if attrs[:content].respond_to?(:to_unsafe_h)
      attrs[:featured_asset_id] = attrs[:featured_asset_id].presence if attrs.key?(:featured_asset_id)
      attrs[:author_id] = attrs[:author_id].presence if attrs.key?(:author_id)
      attrs
    end

    private

    def write!(attributes, lock_version:, revision: nil)
      Post.transaction do
        post.lock!
        raise Conflict, post if lock_version.present? && lock_version.to_i != post.lock_version

        post.assign_attributes(self.class.clean(attributes))
        yield if block_given?
        raise Invalid, post.errors.full_messages unless post.save

        if revision
          post.revisions.create!(kind: revision, user_id: user&.id, title: post.title, excerpt: post.excerpt, content: post.content)
          post.revisions.autosaves.where(user_id: user&.id).delete_all
          prune!
        end
      end
      post
    rescue ActiveRecord::StaleObjectError
      raise Conflict, post.reload
    end

    def prune!
      keep = post.revisions.history.limit(Post::MAX_REVISIONS).pluck(:id)
      post.revisions.history.where.not(id: keep).delete_all
    end

    def parse_time(value)
      return value if value.is_a?(Time) || value.is_a?(ActiveSupport::TimeWithZone)
      return nil if value.blank?

      Time.zone.parse(value.to_s) || raise(Invalid, ['Publish date is not a date.'])
    rescue ArgumentError
      raise Invalid, ['Publish date is not a date.']
    end
  end
end
