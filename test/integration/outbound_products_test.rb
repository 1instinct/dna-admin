require 'test_helper'

# Products sold by another store (vendor/gems/spree_outbound): the link's rules, the cart guard,
# the counted redirect, the storefront attribute and the admin tab.
class OutboundProductsTest < ActionDispatch::IntegrationTest
  include Warden::Test::Helpers

  URL = 'https://shop.example.com/item?tag=me-20'.freeze
  BROWSER = { 'HTTP_USER_AGENT' => 'Mozilla/5.0 (iPhone) Safari/604.1', 'REMOTE_ADDR' => '203.0.113.9' }.freeze

  setup do
    affiliate_store
    @product = affiliate_product
    @link = Spree::OutboundLink.create!(product: @product, url: URL, merchant: 'Example Store')
    @product.reload
    @path = "/api/v1/outbound/#{@product.slug}"
  end

  teardown { Warden.test_reset! }

  def add_to_cart(product)
    order = Spree::Order.create!(email: 'buyer@example.com', store: affiliate_store, currency: 'USD')
    Spree::Cart::AddItem.call(order: order, variant: product.master, quantity: 1)
  end

  test 'only a full https address is accepted' do
    ['', 'http://shop.example.com', 'javascript:alert(1)', '/local', 'https://good.example@evil.example',
     'https://localhost'].each do |url|
      @link.url = url
      refute @link.valid?, "accepted #{url.inspect}"
    end
    @link.url = " #{URL} "
    assert @link.valid?
    assert_equal URL, @link.url
  end

  test 'an outbound product cannot enter a cart and an ordinary one can' do
    refute add_to_cart(@product).success?
    assert add_to_cart(affiliate_product).success?
  end

  test 'the link survives a soft delete' do
    @product.destroy
    assert Spree::OutboundLink.exists?(@link.id)
  end

  test 'redirects to the merchant and counts a repeat once' do
    assert_difference -> { Spree::OutboundClick.count }, 1 do
      2.times { get "#{@path}?src=holiday&url=https://evil.example.com", headers: BROWSER }
    end
    assert_response :found
    assert_equal URL, response.location
    assert_equal 'holiday', Spree::OutboundClick.last.source
  end

  test 'a bot is redirected but not counted' do
    assert_no_difference -> { Spree::OutboundClick.count } do
      get @path, headers: BROWSER.merge('HTTP_USER_AGENT' => 'Googlebot/2.1')
    end
    assert_response :found
  end

  test 'a hidden, ordinary or unknown product is a 404' do
    @product.update!(available_on: 1.day.from_now)
    [@path, "/api/v1/outbound/#{affiliate_product.slug}", '/api/v1/outbound/nope'].each do |path|
      get path, headers: BROWSER
      assert_response :not_found
    end
  end

  test 'the storefront API describes the link without the merchant URL' do
    get "/api/v2/storefront/products/#{@product.slug}"
    assert_response :success
    assert_equal({ 'merchant' => 'Example Store', 'show_price' => false, 'path' => @path },
                 JSON.parse(response.body).dig('data', 'attributes', 'outbound'))
    refute_includes response.body, 'shop.example.com'

    get '/api/v2/storefront/products'
    assert_response :success
  end

  test 'only an admin can edit the link' do
    tab = "/admin/products/#{@product.slug}/outbound_link"
    change = { outbound_link: { url: URL, merchant: 'Other Store' } }

    login_as(create(:user), scope: :spree_user)
    put tab, params: change
    assert_equal 'Example Store', @link.reload.merchant

    admin = create(:user)
    admin.spree_roles << Spree::Role.find_or_create_by!(name: 'admin')
    login_as(admin, scope: :spree_user)
    get "#{tab}/edit"
    assert_response :success
    assert_includes response.body, 'Outbound link'
    put tab, params: change
    assert_equal 'Other Store', @link.reload.merchant
    delete tab
    refute Spree::OutboundLink.exists?(@link.id)
  end
end
