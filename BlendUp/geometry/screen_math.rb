module BlendUp
module Geometry
  # Các phép chiếu/toán học dựa trên "pickray" của SketchUp View.
  # KHÔNG giữ state, KHÔNG biết gì về selection hay tool đang chạy -> có thể
  # dùng chung cho GrabTool, RotateJumpTool, MoveJumpTool, v.v. mà không sợ
  # đụng namespace hay phải copy-paste khi merge nhiều tool vào 1 extension.
  module ScreenMath
    module_function

    # Vật thể có đang nằm phía trước camera không (tránh vẽ/snap nhầm điểm
    # nằm sau lưng camera).
    def in_front_of_camera?(view, point)
      view.camera.direction.dot(point - view.camera.eye) > 0
    end

    # Giao điểm giữa tia chuột (pickray tại x,y) và mặt phẳng đi qua
    # `plane_point`, mặc định vuông góc với hướng nhìn camera (mặt phẳng
    # song song màn hình đi qua điểm đó).
    def plane_intersection(view, x, y, plane_point, plane_normal = view.camera.direction)
      ray = view.pickray(x, y)
      origin, direction = ray[0], ray[1]
      denom = direction.dot(plane_normal)
      return nil if denom.abs < 1.0e-6

      t = (plane_point - origin).dot(plane_normal) / denom
      origin + Geom::Vector3d.new(direction.x * t, direction.y * t, direction.z * t)
    end

    # Góc 2D (radian) của điểm (x,y) quanh tâm `pivot` SAU KHI đã chiếu tâm đó
    # xuống màn hình. Dùng cho rotate theo trục khoá: chiếu tia chuột lên mặt
    # phẳng 3D (plane_intersection) sẽ giật khi mặt phẳng đó gần như nằm dọc
    # màn hình (edge-on với camera, mẫu số ~0 -> điểm giao nhảy rất mạnh dù
    # chuột chỉ nhích nhẹ). Góc 2D quanh tâm chiếu thì luôn ổn định ở MỌI góc
    # nhìn, cho cảm giác "hút" theo chuột y hệt closest_point_on_axis bên
    # GrabTool. Trả về nil nếu chuột đứng ngay tâm (khoảng cách quá nhỏ).
    def screen_angle(view, pivot, x, y)
      center = view.screen_coords(pivot)
      dx = x - center.x
      dy = y - center.y
      return nil if Math.hypot(dx, dy) < 2.0
      Math.atan2(dy, dx)
    end

    # Điểm trên đường thẳng (origin + axis) gần tia chuột nhất
    # (closest point giữa 2 đường thẳng chéo nhau trong không gian 3D).
    def closest_point_on_axis(view, x, y, origin, axis)
      ray = view.pickray(x, y)
      ray_origin, ray_dir = ray[0], ray[1]
      axis_dir = axis.normalize

      w0 = origin - ray_origin
      a = 1.0
      b = axis_dir.dot(ray_dir)
      c = ray_dir.dot(ray_dir)
      d = axis_dir.dot(w0)
      e = ray_dir.dot(w0)
      denom = a * c - b * b
      return origin if denom.abs < 1.0e-9

      t = (b * e - c * d) / denom
      origin.offset(axis_dir, t)
    end

    # So khớp hướng kéo chuột (origin_pt -> drag_target_pt trên màn hình 2D)
    # với trục nào trong `axis_vectors` (Hash { ten => Vector3d }) khớp nhất
    # khi nhìn từ camera hiện tại. Trả về nil-an-toàn: nếu kéo quá ngắn hoặc
    # trục nào đó gần như song song hướng nhìn (chiếu xuống màn hình = 1 điểm),
    # trục đó bị bỏ qua; nếu không trục nào so khớp được thì trả về trục đầu
    # tiên trong hash làm mặc định.
    def best_matching_axis(view, origin_pt, drag_target_pt, axis_vectors)
      origin_2d = view.screen_coords(origin_pt)
      target_2d = view.screen_coords(drag_target_pt)
      drag_dx = target_2d.x - origin_2d.x
      drag_dy = target_2d.y - origin_2d.y
      drag_len = Math.hypot(drag_dx, drag_dy)
      return axis_vectors.keys.first if drag_len < 1.0e-6

      best_axis = axis_vectors.keys.first
      best_score = -1.0
      ref_len = [origin_pt.distance(view.camera.eye) * 0.1, 1.0].max

      axis_vectors.each do |name, axis|
        axis_2d = view.screen_coords(origin_pt.offset(axis, ref_len))
        adx = axis_2d.x - origin_2d.x
        ady = axis_2d.y - origin_2d.y
        axis_len = Math.hypot(adx, ady)
        next if axis_len < 1.0e-6

        cos_sim = ((drag_dx * adx + drag_dy * ady) / (drag_len * axis_len)).abs
        if cos_sim > best_score
          best_score = cos_sim
          best_axis = name
        end
      end

      best_axis
    end

    # Nhân Vector3d với 1 hệ số vô hướng.
    #
    # QUAN TRỌNG: Geom::Vector3d#* trong SketchUp API là TÍCH CÓ HƯỚNG
    # (cross product) chứ không phải nhân vô hướng, và nó đòi hỏi tham số
    # phải là Vector3d. Viết `vector * 0.1` sẽ raise lỗi kiểu. Luôn dùng hàm
    # này (hoặc nhân tay từng thành phần x/y/z) khi cần scale 1 vector.
    def scale_vector(vector, factor)
      Geom::Vector3d.new(vector.x * factor, vector.y * factor, vector.z * factor)
    end

    # Vector dọc theo 1 trục với độ dài `distance` (có thể âm, tức ngược chiều axis).
    def vector_along_axis(axis, distance)
      Geom::Vector3d.new(axis.x * distance, axis.y * distance, axis.z * distance)
    end
  end
end
end
