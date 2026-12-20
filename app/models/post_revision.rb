# A saved copy of a post's title, excerpt and blocks: one per explicit save, publish or restore,
# and one rolling autosave per editor for a post that is already published (whose live content an
# autosave must not change). Posts::Editor writes them and keeps at most Post::MAX_REVISIONS.
class PostRevision < Spree::Base
  KINDS = %w[save publish autosave restore].freeze

  belongs_to :post
  belongs_to :user, class_name: Spree.user_class.to_s, optional: true

  validates :kind, inclusion: { in: KINDS }

  scope :autosaves, -> { where(kind: 'autosave') }
  scope :history, -> { where.not(kind: 'autosave') }

  def word_count
    Posts::Blocks.word_count(content)
  end
end
