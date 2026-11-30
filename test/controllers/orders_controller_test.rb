require "test_helper"

class OrdersControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:one)
    @other_user = users(:two)

    sign_in_as(@user)
  end

  test "chỉ hiển thị đơn hàng của tài khoản đang đăng nhập" do
    own_order = create_order_for(@user)
    other_order = create_order_for(@other_user)

    get orders_url

    assert_response :success
    assert_includes response.body, own_order.order_number
    assert_not_includes response.body, other_order.order_number
  end

  test "người dùng có thể xem chi tiết đơn hàng của mình" do
    order = create_order_for(@user)

    get order_url(order)

    assert_response :success
    assert_includes response.body, order.order_number
    assert_includes response.body, order.recipient_name
  end

  test "người dùng không thể xem đơn hàng của tài khoản khác" do
    other_order = create_order_for(@other_user)

    get order_url(other_order)

    assert_response :not_found
  end

  # DANH SÁCH ĐƠN HÀNG

  test "hiển thị danh sách trống khi chưa có đơn hàng" do
    get orders_url

    assert_response :success
  end

  test "sắp xếp đơn hàng mới nhất lên trước" do
    older_order = create_order_for(@user)
    newer_order = create_order_for(@user)

    older_order.update!(created_at: 2.days.ago)
    newer_order.update!(created_at: 1.day.ago)

    get orders_url

    assert_response :success
    assert_operator response.body.index(newer_order.order_number),
                    :<,
                    response.body.index(older_order.order_number)
  end

    test "API trả về trạng thái thanh toán của đơn VNPAY" do
    order = create_order_for(@user)
    order.update!(
      payment_method: :vnpay,
      payment_status: :unpaid,
      payment_expires_at: 15.minutes.from_now
    )

    get payment_status_order_url(order)

    assert_response :success

    data = JSON.parse(response.body)

    assert_equal "unpaid", data["payment_status"]
    assert_equal false, data["paid"]
    assert_equal false, data["expired"]
  end

  test "người dùng không thể kiểm tra thanh toán đơn của tài khoản khác" do
    other_order = create_order_for(@other_user)

    get payment_status_order_url(other_order)

    assert_response :not_found
  end

  test "khách hàng có thể tạo phiên VNPAY mới khi phiên cũ hết hạn" do
    order = create_order_for(@user)
    order.update!(
      payment_method: :vnpay,
      payment_status: :unpaid,
      status: :pending,
      payment_expires_at: 1.minute.ago
    )

    post retry_payment_order_url(order)

    assert_redirected_to payment_order_url(order)
    assert_operator order.reload.payment_expires_at, :>, Time.current
  end

  test "không tạo phiên thanh toán mới khi phiên hiện tại còn hạn" do
    order = create_order_for(@user)
    original_expiry = 10.minutes.from_now

    order.update!(
      payment_method: :vnpay,
      payment_status: :unpaid,
      status: :pending,
      payment_expires_at: original_expiry
    )

    post retry_payment_order_url(order)

    assert_redirected_to payment_order_url(order)
    assert_equal original_expiry.to_i, order.reload.payment_expires_at.to_i
  end

  # HỦY ĐƠN HÀNG

  test "khách hàng có thể hủy đơn COD và hoàn tồn kho" do
    product = products(:one)
    product.update!(name: "Sản phẩm kiểm thử hủy đơn COD",
                    stock: 3, sold_count: 4)

    order = create_order_for(@user)
    order.order_items.create!(
      product: product,
      product_name: product.name,
      quantity: 2,
      unit_price: 100_000,
      total_price: 200_000
    )

    post cancel_order_url(order)

    assert_redirected_to order_url(order)
    assert_equal "cancelled", order.reload.status
    assert_equal 5, product.reload.stock
    assert_equal 2, product.sold_count
  end

  test "hủy đơn hàng sẽ hoàn lại lượt sử dụng voucher" do
    promotion = PromotionCode.create!(
      code: "CANCEL10",
      discount_type: :percentage,
      discount_value: 10,
      used_count: 1
    )

    order = create_order_for(@user)
    order.update!(promotion_code: promotion.code)

    post cancel_order_url(order)

    assert_redirected_to order_url(order)
    assert_equal 0, promotion.reload.used_count
    assert_equal "cancelled", order.reload.status
  end

  test "không hoàn tồn kho hai lần khi hủy đơn hàng" do
    product = products(:one)
    product.update!(name: "Sản phẩm kiểm thử hủy đơn hai lần",
                    stock: 3, sold_count: 2)

    order = create_order_for(@user)
    order.order_items.create!(
      product: product,
      product_name: product.name,
      quantity: 2,
      unit_price: 100_000,
      total_price: 200_000
    )

    post cancel_order_url(order)
    assert_equal 5, product.reload.stock
    assert_equal 0, product.sold_count

    post cancel_order_url(order)

    assert_equal 5, product.reload.stock
    assert_equal 0, product.reload.sold_count
    assert_equal "cancelled", order.reload.status
  end

  test "không thể hủy đơn VNPAY đã thanh toán hoặc đơn đã xác nhận" do
    paid_order = create_order_for(@user)
    paid_order.update!(
      payment_method: :vnpay,
      payment_status: :paid
    )

    post cancel_order_url(paid_order)

    assert_redirected_to order_url(paid_order)
    assert_equal "pending", paid_order.reload.status
    assert_equal "paid", paid_order.payment_status

    confirmed_order = create_order_for(@user)
    confirmed_order.update!(status: :confirmed)

    post cancel_order_url(confirmed_order)

    assert_redirected_to order_url(confirmed_order)
    assert_equal "confirmed", confirmed_order.reload.status
  end

  test "khách hàng không thể hủy đơn hàng của tài khoản khác" do
    other_order = create_order_for(@other_user)

    post cancel_order_url(other_order)

    assert_response :not_found
    assert_equal "pending", other_order.reload.status
  end

  private

  def create_order_for(user)
    user.orders.create!(
      recipient_name: "Nguyễn Văn A",
      phone: "0901234567",
      province: "Tỉnh kiểm thử",
      ward: "Phường kiểm thử",
      street_address: "123 Đường kiểm thử",
      subtotal: 100_000,
      shipping_fee: 20_000,
      total: 120_000,
      payment_method: :cod,
      payment_status: :unpaid,
      status: :pending
    )
  end
end
