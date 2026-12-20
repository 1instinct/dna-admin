module Spree
  module Api
    module V1
      # Published posts for the storefront and the apps. No auth.
      #
      #   GET /api/v1/posts?page=&per_page=&tag=&search=
      #       { data: [summary], meta: { page, per_page, total_count, total_pages, tags } }
      #   GET /api/v1/posts/:slug                 { data: post with its blocks }; 404 unless live
      #   GET /api/v1/posts/:slug?preview=<token> the post behind that private preview link, in any
      #                                           status (the slug in the path is then ignored)
      class PostsController < Spree::Api::BaseController
        MAX_PER_PAGE = 50

        skip_before_action :authenticate_user, raise: false

        def index
          page = [params[:page].to_i, 1].max
          per_page = params[:per_page].to_i
          per_page = 12 unless (1..MAX_PER_PAGE).cover?(per_page)
          scope = Post.live.includes(:author, featured_asset: { file_attachment: :blob })
                      .tagged(params[:tag]).search_text(params[:search]).recent
          total = scope.count
          posts = scope.offset((page - 1) * per_page).limit(per_page)

          render json: {
            data: posts.map { |p| presenter(p).summary },
            meta: {
              page: page,
              per_page: per_page,
              total_count: total,
              total_pages: (total / per_page.to_f).ceil,
              tags: Post.live.all_tags
            }
          }
        end

        def show
          post = if params[:preview].present?
                   Post.find_by(preview_token: params[:preview].to_s)
                 else
                   Post.live.find_by(slug: params[:slug].to_s.downcase)
                 end
          return render(json: { error: 'Not found' }, status: :not_found) unless post

          response.headers['Cache-Control'] = 'private, no-store' if params[:preview].present?
          render json: { data: presenter(post).full.merge(preview: params[:preview].present? && !post.live?) }
        end

        private

        def presenter(post)
          Posts::Presenter.new(post, base_url: request.base_url)
        end
      end
    end
  end
end
