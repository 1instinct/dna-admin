Spree::Core::Engine.add_routes do
  namespace :api do
    namespace :v1 do
      get 'outbound/:slug', to: 'outbound#show', as: :outbound, constraints: { slug: %r{[^/]+} }, format: false
    end
  end

  namespace :admin do
    resources :products, only: [] do
      resource :outbound_link, only: %i[edit update destroy]
    end
  end
end
