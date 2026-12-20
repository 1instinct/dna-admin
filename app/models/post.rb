# A block-based post: an article, news item or journal entry written in the admin's block editor
# (or the native app) and read by the storefront through GET /api/v1/posts.
#
# Status is draft, published or archived. A published post with a future published_at is
# scheduled: it is left out of .live until that time passes, so going live needs no job.
#
# Editing goes through Posts::Editor, which keeps the revision history, the autosaves and the
# conflict check (lock_version). The content is normalised by Posts::Blocks on every save.
class Post < Spree::Base
  STATUSES = %w[draft published archived].freeze
  MAX_REVISIONS = 50

  belongs_to :author, class_name: Spree.user_class.to_s, optional: true
  belongs_to :featured_asset, class_name: 'ContentAsset', optional: true
  has_many :revisions, -> { order(created_at: :desc, id: :desc) }, class_name: 'PostRevision', dependent: :delete_all

  validates :status, inclusion: { in: STATUSES }
  validates :title, length: { maximum: 255 }
  validates :slug, uniqueness: { case_sensitive: false }, allow_nil: true,
                   format: { with: /\A[a-z0-9]+(?:-[a-z0-9]+)*\z/, message: 'may only hold lowercase letters, digits and single dashes' }
  validates :slug, length: { maximum: 150 }
  validates :meta_title, length: { maximum: 255 }
  validates :meta_description, length: { maximum: 320 }
  validates :excerpt, length: { maximum: 1000 }
  validate :content_is_valid
  validate :publishable, if: -> { status == 'published' }

  before_validation :normalize_fields
  before_validation :ensure_preview_token, on: :create

  self.whitelisted_ransackable_attributes = %w[title slug status]

  scope :live, -> { where(status: 'published').where('posts.published_at <= ?', Time.current) }
  scope :scheduled, -> { where(status: 'published').where('posts.published_at > ?', Time.current) }
  scope :drafts, -> { where(status: 'draft') }
  scope :archived, -> { where(status: 'archived') }
  scope :tagged, ->(tag) { tag.present? ? where('? = ANY (posts.tags)', tag.to_s.downcase) : all }
  scope :recent, -> { order(Arel.sql('posts.published_at DESC NULLS LAST'), id: :desc) }
  scope :search_text, lambda { |q|
    next all if q.blank?

    where('posts.title ILIKE :q OR posts.excerpt ILIKE :q OR posts.content::text ILIKE :q', q: "%#{sanitize_sql_like(q.to_s)}%")
  }

  # Every tag in the relation it's called on (Post.live.all_tags), sorted.
  def self.all_tags
    unscope(:order, :select, :includes).distinct.pluck(Arel.sql('unnest(posts.tags)')).sort
  end

  def live?
    status == 'published' && published_at.present? && published_at <= Time.current
  end

  def scheduled?
    status == 'published' && published_at.present? && published_at > Time.current
  end

  # draft | scheduled | published | archived, as the editor and lists show it.
  def display_status
    scheduled? ? 'scheduled' : status
  end

  def blocks
    Array(content && content['blocks'])
  end

  def plain_text
    Posts::Blocks.plain_text(content)
  end

  def reading_minutes
    [(word_count / 225.0).ceil, 1].max
  end

  # The excerpt the editor wrote, or the first paragraph.
  def summary
    excerpt.presence || Posts::Blocks.excerpt(content)
  end

  def rotate_preview_token!
    update_column(:preview_token, self.class.new_preview_token)
  end

  def self.new_preview_token
    SecureRandom.urlsafe_base64(24)
  end

  def self.slug_for(title, except_id: nil)
    base = title.to_s.parameterize.first(140).sub(/-+\z/, '')
    return nil if base.blank?

    candidate = base
    n = 2
    while where.not(id: except_id).where('LOWER(slug) = ?', candidate).exists?
      candidate = "#{base}-#{n}"
      n += 1
    end
    candidate
  end

  private

  def normalize_fields
    self.title = title.to_s.squish
    self.slug = slug.to_s.strip.downcase.presence
    # A blank slug follows the title; one the editor typed is kept.
    self.slug ||= self.class.slug_for(title, except_id: id) if title.present?
    self.tags = Array(tags).flat_map { |t| t.to_s.split(',') }.map { |t| t.strip.downcase.first(50) }.reject(&:blank?).uniq.first(30)
    self.excerpt = excerpt.to_s.strip.presence
    self.meta_title = meta_title.to_s.strip.presence
    self.meta_description = meta_description.to_s.strip.presence
    self.published_at ||= Time.current if status == 'published'
    if content_changed? || new_record?
      @content_errors = []
      document, @content_errors = Posts::Blocks.normalize(content)
      self.content = document
      self.word_count = Posts::Blocks.word_count(document)
    end
  end

  def ensure_preview_token
    self.preview_token ||= self.class.new_preview_token
  end

  def content_is_valid
    Array(@content_errors).each { |message| errors.add(:content, message) }
  end

  def publishable
    errors.add(:title, "can't be blank when the post is published") if title.blank?
    errors.add(:content, "can't be empty when the post is published") if blocks.empty?
  end
end
