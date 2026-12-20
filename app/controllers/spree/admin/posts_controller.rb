module Spree
  module Admin
    # Posts and the block editor (app/assets/javascripts/spree/backend/post_editor.js).
    #
    # HTML: GET /admin/posts (status tabs, search, tag), POST /admin/posts (a new draft, then its
    # editor), GET /admin/posts/:id/edit (the editor), DELETE /admin/posts/:id.
    # JSON (the editor's script, session auth with the CSRF token); changes carry lock_version and
    # a stale one is 409 { error: { code: "conflict" }, data: <the post now> }:
    #   GET   /admin/posts/:id.json                         the post, and this editor's newer autosave
    #   PATCH /admin/posts/:id/autosave.json                { post, lock_version }
    #   PATCH /admin/posts/:id.json                         { post, lock_version }  save, with a revision
    #   POST  /admin/posts/:id/publish.json                 { post, lock_version, published_at? }
    #   POST  /admin/posts/:id/unpublish.json               { lock_version }
    #   POST  /admin/posts/:id/preview_token.json           a new private preview link
    #   GET   /admin/posts/:id/revisions.json               history, newest first
    #   GET   /admin/posts/:id/revisions/:revision_id.json  one revision with its blocks
    #   POST  /admin/posts/:id/revisions/:revision_id/restore.json { lock_version }
    #   POST  /admin/posts/uploads.json                     multipart file: an image into the media library
    #   GET   /admin/posts/media.json?q=                    media library images to pick from
    #   GET   /admin/posts/products.json?q=                 products for the product block
    class PostsController < Spree::Admin::BaseController
      include AdminJsonEndpoints

      PER_PAGE = 25
      TABS = %w[all draft scheduled published archived].freeze

      before_action :load_post, except: %i[index create uploads media products]

      rescue_from Posts::Editor::Conflict do |e|
        render json: { error: { code: 'conflict', message: e.message }, data: present(e.post) }, status: :conflict
      end

      rescue_from Posts::Editor::Invalid do |e|
        if json_request?
          render json: { error: { code: 'invalid', message: e.message, details: e.errors } }, status: :unprocessable_entity
        else
          flash[:error] = e.message
          redirect_to spree.admin_posts_path
        end
      end

      def index
        @tab = TABS.include?(params[:status]) ? params[:status] : 'all'
        scope = Post.includes(:author)
        scope = case @tab
                when 'draft' then scope.drafts
                when 'scheduled' then scope.scheduled
                when 'published' then scope.live
                when 'archived' then scope.archived
                else scope.where.not(status: 'archived')
                end
        scope = scope.search_text(params[:q]).tagged(params[:tag])
        @posts = scope.order(updated_at: :desc, id: :desc).page(params[:page]).per(PER_PAGE)
        @counts = {
          'all' => Post.where.not(status: 'archived').count,
          'draft' => Post.drafts.count,
          'scheduled' => Post.scheduled.count,
          'published' => Post.live.count,
          'archived' => Post.archived.count
        }
      end

      def create
        post = Posts::Editor.create!(user: try_spree_current_user)
        redirect_to spree.edit_admin_post_path(post)
      end

      def edit
        @editor_config = editor_config
      end

      def show
        editor = Posts::Editor.new(@post, user: try_spree_current_user)
        autosave = editor.pending_autosave
        render json: {
          data: present(@post),
          autosave: autosave && revision_json(autosave, content: true)
        }
      end

      def autosave
        result = editor.autosave!(post_params, lock_version: params[:lock_version])
        render json: { data: present(@post), saved: result.to_s, saved_at: Time.current.iso8601 }
      end

      def update
        editor.save!(post_params, lock_version: params[:lock_version])
        render json: { data: present(@post) }
      end

      def publish
        editor.publish!(post_params, lock_version: params[:lock_version], published_at: params[:published_at])
        render json: { data: present(@post) }
      end

      def unpublish
        editor.unpublish!(lock_version: params[:lock_version])
        render json: { data: present(@post) }
      end

      def preview_token
        @post.rotate_preview_token!
        render json: { data: present(@post.reload) }
      end

      def revisions
        list = @post.revisions.includes(:user).limit(Post::MAX_REVISIONS + 10)
        render json: { data: list.map { |r| revision_json(r) } }
      end

      def revision
        render json: { data: revision_json(@post.revisions.find(params[:revision_id]), content: true) }
      end

      def restore_revision
        editor.restore!(@post.revisions.find(params[:revision_id]), lock_version: params[:lock_version])
        render json: { data: present(@post) }
      end

      def destroy
        @post.destroy!
        respond_to do |format|
          format.html do
            flash[:success] = "\"#{@post.title.presence || 'Untitled'}\" deleted."
            redirect_to spree.admin_posts_path
          end
          format.json { head :no_content }
        end
      end

      # Editor.js image tool shape: { success: 1, file: { url, asset_id } }.
      def uploads
        file = params[:file] || params[:image]
        return render(json: { success: 0, error: { message: 'Choose an image.' } }, status: :unprocessable_entity) unless file

        asset = ContentAsset.new(tag: 'posts', alt_text: params[:alt].to_s.first(255).presence)
        asset.file.attach(file)
        if asset.save
          render json: { success: 1, file: asset_json(asset) }
        else
          render json: { success: 0, error: { message: asset.errors.full_messages.to_sentence } }, status: :unprocessable_entity
        end
      end

      def media
        assets = ContentAsset.with_attached_file.ordered
        assets = assets.merge(ContentAsset.search(params[:q])) if params[:q].present?
        render json: { data: assets.limit(60).map { |a| asset_json(a) } }
      end

      def products
        scope = Spree::Product.not_deleted.order(updated_at: :desc)
        scope = scope.where('spree_products.name ILIKE ?', "%#{Post.sanitize_sql_like(params[:q].to_s)}%") if params[:q].present?
        render json: { data: scope.limit(20).map { |p| { slug: p.slug, name: p.name } } }
      end

      private

      def model_class
        Post
      end

      def load_post
        @post = Post.find(params[:id])
      end

      def editor
        Posts::Editor.new(@post, user: try_spree_current_user)
      end

      def post_params
        raw = params[:post]
        return {} unless raw.respond_to?(:to_unsafe_h)

        attrs = raw.permit(:title, :slug, :excerpt, :featured_asset_id, :meta_title, :meta_description, :author_id, :tags, tags: []).to_h
        attrs[:content] = raw[:content].respond_to?(:to_unsafe_h) ? raw[:content].to_unsafe_h : Array(raw[:content]).map { |b| b.respond_to?(:to_unsafe_h) ? b.to_unsafe_h : b } if raw.key?(:content)
        attrs
      end

      def present(post)
        Posts::Presenter.new(post, base_url: request.base_url).editor
      end

      def revision_json(revision, content: false)
        json = {
          id: revision.id,
          kind: revision.kind,
          title: revision.title,
          user: revision.user && { id: revision.user.id, email: revision.user.email },
          word_count: revision.word_count,
          created_at: revision.created_at.iso8601,
          updated_at: revision.updated_at.iso8601
        }
        json.merge!(excerpt: revision.excerpt, content: revision.content) if content
        json
      end

      def asset_json(asset)
        {
          url: absolute(asset.original_url),
          thumbnail_url: absolute(asset.variant_url(:small)),
          large_url: absolute(asset.variant_url(:xl)),
          asset_id: asset.id,
          alt: asset.alt_text.to_s,
          filename: asset.original_filename
        }
      end

      def absolute(path)
        path && (path.start_with?('http') ? path : "#{request.base_url}#{path}")
      end

      def editor_config
        {
          post_url: spree.admin_post_path(@post, format: :json),
          autosave_url: spree.autosave_admin_post_path(@post, format: :json),
          publish_url: spree.publish_admin_post_path(@post, format: :json),
          unpublish_url: spree.unpublish_admin_post_path(@post, format: :json),
          preview_token_url: spree.preview_token_admin_post_path(@post, format: :json),
          revisions_url: spree.revisions_admin_post_path(@post, format: :json),
          uploads_url: spree.uploads_admin_posts_path(format: :json),
          media_url: spree.media_admin_posts_path(format: :json),
          products_url: spree.products_admin_posts_path(format: :json),
          index_url: spree.admin_posts_path,
          embed_hosts: Posts::Blocks::EMBED_HOSTS,
          time_zone: Time.zone.tzinfo.name
        }
      end
    end
  end
end
