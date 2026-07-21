require_relative "../geometry/screen_math"
require_relative "axis_lock_controller"
require_relative "snap_locator"
require_relative "shared_tool_menu"
require_relative "ghost_engine"

module BlendUp
module Tools
  class RotateTool
    include SharedToolMenu
    include GhostEngine

    AXIS_CYCLE = [:free, :z, :x, :y].freeze
    SLOW_FACTOR = 0.10
    CURSOR_SVG = File.join(File.dirname(File.dirname(__FILE__)), "Icons", "cursor_grab.svg")

    def activate
      model = Sketchup.active_model
      if @committed && @selection
        model.select_tool(nil)
        return
      end
      @committed = true
      @selection = model.selection.to_a

      if @selection.empty?
        UI.messagebox("Hãy chọn đối tượng trước khi Rotate.")
        model.select_tool(nil)
        return
      end

      unsupported = @selection.reject do |ent|
        ent.is_a?(Sketchup::Group) || ent.is_a?(Sketchup::ComponentInstance)
      end
      unless unsupported.empty?
        UI.messagebox(
          "Rotate hiện chỉ hỗ trợ Group và Component. " \
          "Hãy gom hình học rời (face/edge) thành Group rồi thử lại."
        )
        model.select_tool(nil)
        return
      end

      bb = Geom::BoundingBox.new
      @selection.each { |ent| bb.add(ent.bounds) }
      @pivot = bb.center
      @bbox = bb
      @guide_radius = bb.diagonal / 2.0
      @guide_radius = 1.m if @guide_radius <= 0 

      # BỨC TƯỜNG 1: Kiểm tra độ nặng để chống treo máy (Gọi từ GhostEngine).
      # Nếu Ghost Mode đang bật thì gộp luôn bước gom điểm ghost vào CÙNG một
      # lượt duyệt cây (thay vì duyệt riêng 2 lần) để đỡ khựng máy với model nặng.
      if effective_ghost_mode?
        @is_too_heavy, @ghost_triangles = analyze_ghost_geometry(@selection, 200000)
      else
        @is_too_heavy = check_heavy(@selection, 200000)
      end

      @original_transforms = {}
      @original_centers = {} 
      @selection.each do |ent| 
        @original_transforms[ent] = ent.transformation 
        @original_centers[ent] = ent.bounds.center
      end

      @snap = SnapLocator.new(@selection, @original_transforms)

      @state = :rotating 
      @axis = :free
      @total_angle = 0.0 
      @base_angle = 0.0
      @base_reference_vector = nil
      @screen_angle_prev = nil
      @needs_rebase = true

      @cmd_alt_pressed = false
      @last_cmd_alt_pressed = false
      @shift_pressed = false
      @last_shift_pressed = false

      @candidate_face = nil
      @candidate_face_transform = nil
      @custom_axis_normal = nil

      @last_x = nil
      @last_y = nil
      @mouse_move_count = 0 

      @ghost_triangles ||= []
      @real_is_visible = true

      model.start_operation("Rotate", true)

      if effective_ghost_mode?
        @selection.each { |e| e.hidden = true if e.valid? }
        model.selection.clear
        @real_is_visible = false
      end

      @committed = false
      BlendUp::Tools.operation_in_progress = true
      Sketchup.vcb_label = "Angle"
      Sketchup.vcb_value = "0.0"
      update_status_text

      @grab_cursor_id ||= UI.create_cursor(CURSOR_SVG, 16, 16)
      UI.set_cursor(@grab_cursor_id)

      model.active_view.invalidate
    end

    def on_ghost_mode_toggled(view)
      if effective_ghost_mode?
        @ghost_triangles = collect_ghost_geometry(@selection) if @ghost_triangles.empty? && !@is_too_heavy
        @selection.each { |e| e.hidden = true if e.valid? }
        Sketchup.active_model.selection.clear
        @real_is_visible = false
      else
        restore_visibility
        apply_preview(force: true)
      end
      view.invalidate
    end

    def restore_visibility
      return if @real_is_visible
      @selection.each { |e| e.hidden = false if e.valid? }
      @real_is_visible = true
    end

    def effective_snap_enabled?
      BlendUp::Tools::SharedToolMenu.settings[:snap_enabled]
    end

    def effective_angle_snap?
      base_snap = BlendUp::Tools::SharedToolMenu.settings[:angle_snap]
      # Giữ Cmd hoặc Alt sẽ đảo ngược chế độ Angle Snap
      !!(base_snap ^ @cmd_alt_pressed)
    end

    def effective_ghost_mode?
      BlendUp::Tools::SharedToolMenu.settings[:ghost_mode]
    end
    
    def enter_face_picking_mode(view)
      @state = :picking_face
      @candidate_face = nil
      @needs_rebase = true
      Sketchup.status_text = "Click a face to lock rotation axis. Press ESC / DOWN to cancel."
      view.invalidate
    end

    def deactivate(view)
      abort_if_needed
      @ghost_triangles.clear if @ghost_triangles
      view.invalidate
    end

    def onSetCursor
      @grab_cursor_id ||= UI.create_cursor(CURSOR_SVG, 16, 16)
      UI.set_cursor(@grab_cursor_id)
    end

    def onCancel(_reason, view)
      if @state == :waiting_for_input
        restore_visibility
        Sketchup.active_model.select_tool(nil)
        view.invalidate
        return
      end

      if @state == :picking_face
        @state = :rotating
        set_axis(:free, view)
        update_status_text
        view.invalidate
        return
      end

      return if @committed
      abort_if_needed
      Sketchup.active_model.select_tool(nil)
      view.invalidate
    end

    def onMouseMove(flags, x, y, view)
      return if @state == :waiting_for_input
      @mouse_move_count ||= 0
      @mouse_move_count += 1
      return if @mouse_move_count <= 3

      @last_x, @last_y = x, y
      @shift_pressed = (flags & MK_SHIFT == MK_SHIFT)

      if @state == :picking_face
        update_custom_axis_candidate(view, x, y)
        view.invalidate
        return
      end

      update_from_last_position(view)
      view.invalidate
    end

    def onLButtonDown(_flags, _x, _y, view)
      if @state == :waiting_for_input
        Sketchup.active_model.select_tool(nil)
      elsif @state == :picking_face
        if @candidate_face
          @custom_axis_normal = @candidate_face.normal.transform(@candidate_face_transform).normalize
          @state = :rotating
          set_axis(:custom, view)
        else
          @state = :rotating
          set_axis(:free, view)
        end
        update_status_text
      else
        finish_tool
      end
    end

    # --- NHẬN DIỆN PHÍM TẮT ĐA NỀN TẢNG ---
    def cycle_axis_key?(key)
      if Sketchup.platform == :platform_win
        key == 9 # Tab
      else
        key == VK_ALT || key == 9 # Option hoặc Tab trên Mac
      end
    end

    def invert_snap_key?(key)
      if Sketchup.platform == :platform_win
        key == VK_ALT # Giữ Alt trên Windows
      else
        key == VK_COMMAND # Giữ Cmd trên Mac
      end
    end
    # -------------------------------------

    def onKeyDown(key, repeat, _flags, view)
      return false if @state == :waiting_for_input
      handled = true
      
      if cycle_axis_key?(key)
        cycle_axis(view) if repeat.to_i <= 1 && @state != :picking_face
      elsif invert_snap_key?(key)
        @cmd_alt_pressed = true
        @needs_rebase = true 
        update_from_last_position(view) unless @state == :picking_face
      elsif key == VK_SHIFT   
        @shift_pressed = true
        @needs_rebase = true 
        update_from_last_position(view) unless @state == :picking_face
      elsif key == VK_CONTROL
        if repeat.to_i <= 1
          current = BlendUp::Tools::SharedToolMenu.settings[:pivot_point]
          BlendUp::Tools::SharedToolMenu.settings[:pivot_point] = (current == :individual) ? :selection_center : :individual
          apply_preview(force: true)
          view.invalidate
          update_status_text
        end
      else
        case key
        when VK_UP    then set_axis(:z, view) unless @state == :picking_face
        when VK_LEFT  then set_axis(:x, view) unless @state == :picking_face
        when VK_RIGHT then set_axis(:y, view) unless @state == :picking_face
        when VK_DOWN  
          if @state == :picking_face
            @state = :rotating
            set_axis(:free, view)
          else
            set_axis(:free, view)
          end
          update_status_text
        else
          handled = false
        end
      end
      view.invalidate
      handled
    end

    def onKeyUp(key, _repeat, _flags, view)
      return false if @state == :waiting_for_input
      handled = true
      
      if invert_snap_key?(key)
        @cmd_alt_pressed = false
        @needs_rebase = true
        update_from_last_position(view) unless @state == :picking_face
      elsif key == VK_SHIFT   
        @shift_pressed = false
        @needs_rebase = true
        update_from_last_position(view) unless @state == :picking_face
      else 
        handled = false
      end
      
      view.invalidate
      handled
    end

    def onUserText(text, view)
      cleaned = text.to_s.gsub(/[^\d.\-]/, "")
      degrees_value = Float(cleaned) rescue nil
      return unless degrees_value

      final_degrees = @total_angle < 0 ? -degrees_value.abs : degrees_value.abs
      @total_angle = final_degrees.degrees

      if @state == :waiting_for_input
        # Ghi đè vào Operation Rotate vừa xong (transparent update)
        Sketchup.active_model.start_operation("Update Rotate", true, false, true)
        apply_preview(force: true)
        Sketchup.active_model.commit_operation
        update_vcb
      else
        apply_preview(force: true)
        finish_tool
      end
    end

    def draw(view)
      return unless @pivot

      # Tính 1 lần và dùng chung cho toàn bộ draw() thay vì để mỗi hàm con
      # (ghost preview, guide line/circle, angle label) tự gọi lại.
      axis = axis_direction(view)
      angle = effective_angle

      if effective_ghost_mode? && !@real_is_visible
        tr_rot = Geom::Transformation.rotation(@pivot, axis, angle)

        if @is_too_heavy
          view.drawing_color = "purple"
          view.line_width = 2
          corners = (0..7).map { |i| @bbox.corner(i).transform(tr_rot) }
          view.draw(GL_LINES,
            corners[0], corners[1], corners[1], corners[3], corners[3], corners[2], corners[2], corners[0],
            corners[4], corners[5], corners[5], corners[7], corners[7], corners[6], corners[6], corners[4],
            corners[0], corners[4], corners[1], corners[5], corners[2], corners[6], corners[3], corners[7]
          )
        elsif @ghost_triangles.any?
          view.drawing_color = Sketchup::Color.new(255, 128, 0, 180) # Tăng độ rõ nét
          view.line_width = 1
          trans_lines = @ghost_triangles.map { |pt| pt.transform(tr_rot) } # Tr trong rotate là tr_rot
          trans_lines.each_slice(3000) { |chunk| view.draw(GL_LINES, chunk) }
        end
      end

      if @state == :picking_face && @candidate_face
        begin
          points = @candidate_face.vertices.map { |v| v.position.transform(@candidate_face_transform) }
          view.drawing_color = Sketchup::Color.new(255, 0, 255, 64) 
          view.draw(GL_POLYGON, points)
          view.line_width = 3
          view.drawing_color = "magenta"
          view.draw(GL_LINE_LOOP, points)
          center = @candidate_face.bounds.center.transform(@candidate_face_transform)
          normal = @candidate_face.normal.transform(@candidate_face_transform).normalize
          view.draw(GL_LINES, [center, center.offset(normal, view.pixels_to_model(50, center))])
        rescue
        end
      end

      if @axis == :free
        draw_guide_circle(view, axis)
      else
        draw_axis_guide_line(view, axis)
      end

      draw_angle_label(view, angle)
    end

    private

    def update_custom_axis_candidate(view, x, y)
      @custom_axis_ip ||= Sketchup::InputPoint.new
      @custom_axis_ip.pick(view, x, y)
      if @custom_axis_ip.face
        @candidate_face = @custom_axis_ip.face
        @candidate_face_transform = @custom_axis_ip.transformation
        view.tooltip = "Click to rotate around this Face's normal"
      else
        @candidate_face = nil
        view.tooltip = "Click to Cancel (Free Rotate)"
      end
    end

    def update_from_last_position(view)
      return unless @last_x && @last_y

      # GIẢM TỐC ĐỘ XUỐNG 10% NẾU GIỮ SHIFT VÀ ANGLE SNAP TẮT
      factor = (@shift_pressed && !effective_angle_snap?) ? SLOW_FACTOR : 1.0

      # Lớp bảo vệ thứ 2 chống nhảy góc: tự phát hiện Shift/Cmd đổi trạng thái
      # ngay tại đây (dùng chung cho cả 2 nhánh bên dưới), phòng trường hợp về
      # sau có code path nào đổi @shift_pressed/@cmd_alt_pressed mà quên set
      # @needs_rebase từ bên ngoài (onKeyDown/onKeyUp hiện đã set đúng, đây chỉ
      # là lớp dự phòng, giống cách free-mode vẫn luôn làm).
      shift_changed = @shift_pressed != @last_shift_pressed
      cmd_alt_changed = @cmd_alt_pressed != @last_cmd_alt_pressed
      @last_shift_pressed = @shift_pressed
      @last_cmd_alt_pressed = @cmd_alt_pressed

      # Tính trục 1 lần duy nhất và dùng lại cho cả nhánh free/locked bên
      # dưới, thay vì mỗi chỗ tự gọi lại axis_direction(view).
      axis = axis_direction(view)

      if @axis == :free
        # Free rotate: mặt phẳng xoay = mặt phẳng đối diện camera (ổn định
        # sẵn) nên vẫn dùng phép chiếu 3D như cũ.
        current_vector = vector_from_pivot(@last_x, @last_y, view, @pivot, axis)
        return unless current_vector

        rebase_if_needed(current_vector, shift_changed, cmd_alt_changed)

        raw_delta = signed_angle(@base_reference_vector, current_vector, axis)
        @total_angle = @base_angle + raw_delta * factor
      else
        # Trục bị khoá (x/y/z/custom): dùng góc 2D quanh tâm chiếu thay vì
        # giao tuyến 3D, để tránh giật khi trục gần như edge-on với camera.
        # Cộng dồn từng bước nhỏ (thay vì tính lại từ 1 mốc cố định) nên khi
        # bấm/nhả Shift giữa chừng không bị nhảy góc, và vẫn xoay được nhiều
        # hơn 360° (nhiều vòng) nếu người dùng kéo chuột quay quanh pivot.
        # LƯU Ý: mốc 0° ở đây được neo lại tại đúng thời điểm khoá trục (không
        # phải lúc activate tool) — có chủ đích, vì phép đo đổi từ vector 3D
        # (free-mode) sang góc 2D màn hình (locked-mode), 2 phép đo khác bản
        # chất nên không thể luôn quy về cùng 1 gốc chuột.
        current_angle = Geometry::ScreenMath.screen_angle(view, @pivot, @last_x, @last_y)
        return unless current_angle

        if @needs_rebase || shift_changed || cmd_alt_changed
          @screen_angle_prev = current_angle
          @needs_rebase = false
        end

        step = normalize_angle(current_angle - @screen_angle_prev)
        @screen_angle_prev = current_angle

        # Đảo dấu khi trục quay mặt về phía camera, để chuột kéo theo chiều
        # kim đồng hồ trên màn hình luôn cho cảm giác xoay đúng chiều kim
        # đồng hồ, bất kể trục đang chĩa về hay ra xa camera.
        sign = axis.dot(view.camera.direction) >= 0 ? 1.0 : -1.0
        @total_angle += step * sign * factor
      end

      angle = effective_angle
      apply_preview(axis: axis, angle: angle)
      update_vcb(angle)
    end

    def normalize_angle(angle)
      angle -= 2 * Math::PI while angle > Math::PI
      angle += 2 * Math::PI while angle < -Math::PI
      angle
    end

    def axis_direction(view)
      return @custom_axis_normal if @axis == :custom
      AxisLockController::AXIS_VECTORS[@axis] || view.camera.direction.normalize
    end

    def point_on_rotation_plane(x, y, view, pivot = @pivot, axis = axis_direction(view))
      Geometry::ScreenMath.plane_intersection(view, x, y, pivot, axis)
    end

    def vector_from_pivot(x, y, view, pivot = @pivot, axis = axis_direction(view))
      point = point_on_rotation_plane(x, y, view, pivot, axis)
      return nil unless point
      vector = point - pivot
      return nil if vector.length == 0
      vector
    end

    def signed_angle(ref, cur, axis)
      cross = ref.cross(cur)
      Math.atan2(cross.dot(axis), ref.dot(cur))
    end

    def rebase_if_needed(current_vector, shift_changed, cmd_alt_changed)
      if @needs_rebase || shift_changed || cmd_alt_changed
        @base_angle = @total_angle
        @base_reference_vector = current_vector.clone
        @needs_rebase = false
      end
    end

    def recompute_from_last_position(view, axis = axis_direction(view))
      return unless @last_x && @last_y

      if @axis == :free
        current_vector = vector_from_pivot(@last_x, @last_y, view, @pivot, axis)
        return unless current_vector
        @base_angle = @total_angle
        @base_reference_vector = current_vector
      else
        current_angle = Geometry::ScreenMath.screen_angle(view, @pivot, @last_x, @last_y)
        return unless current_angle
        @screen_angle_prev = current_angle
      end

      @needs_rebase = false
      apply_preview
    end

    def cycle_axis(view)
      current_index = AXIS_CYCLE.index(@axis) || 0
      next_axis = AXIS_CYCLE[(current_index + 1) % AXIS_CYCLE.length]
      set_axis(next_axis, view)
    end

    def set_axis(new_axis, view)
      return if new_axis == @axis

      # Góc @total_angle chỉ có ý nghĩa "xoay đúng chiều kim đồng hồ trên
      # màn hình" khi được diễn giải cùng với trục nó được tích luỹ theo.
      # Nếu trục mới nhìn từ camera bị "lật mặt" so với trục cũ (1 trục
      # hướng vào màn hình, trục kia hướng ra phía người dùng) thì áp cùng
      # 1 giá trị góc sẽ cho ra chiều quay ngược lại trên màn hình. Đảo
      # dấu @total_angle theo đúng 2 trục để cảm giác "hút vào trục mới"
      # luôn giữ nguyên chiều đang xoay (CW/CCW) thay vì bị lật.
      old_sign = axis_camera_sign(view)
      @axis = new_axis
      new_axis_vector = axis_direction(view)
      new_sign = axis_camera_sign(view, new_axis_vector)
      @total_angle *= old_sign * new_sign

      @needs_rebase = true
      recompute_from_last_position(view, new_axis_vector)
      update_status_text
    end

    def axis_camera_sign(view, axis = axis_direction(view))
      axis.dot(view.camera.direction) >= 0 ? 1.0 : -1.0
    end

    def effective_angle
      if effective_angle_snap?
        # NẾU GIỮ SHIFT VÀ ANGLE SNAP BẬT -> SNAP THEO TỪNG NẤC 5 ĐỘ
        step = @shift_pressed ? 5.degrees : 90.degrees
        snap_angle(@total_angle, step)
      else
        @total_angle
      end
    end

    def snap_angle(angle, step)
      (angle / step).round * step
    end

    # BỨC TƯỜNG 2: Chống dịch chuyển vật thể thật khi đang Ghost Mode
    def apply_preview(force: false, axis: nil, angle: nil)
      return if effective_ghost_mode? && !force

      view = Sketchup.active_model.active_view
      axis ||= axis_direction(view)
      angle ||= effective_angle

      if BlendUp::Tools::SharedToolMenu.settings[:pivot_point] == :individual
        @selection.each do |ent|
          next unless ent.valid?
          orig_tr = @original_transforms[ent]
          center = @original_centers[ent]
          rotation = Geom::Transformation.rotation(center, axis, angle)
          ent.transformation = rotation * orig_tr
        end
      else
        rotation = Geom::Transformation.rotation(@pivot, axis, angle)
        @selection.each { |ent| ent.transformation = rotation * @original_transforms[ent] if ent.valid? }
      end
    end

    def update_vcb(angle = effective_angle)
      Sketchup.vcb_value = format("%.1f", angle * 180.0 / Math::PI)
    end

    def update_status_text
       cycle_key = Sketchup.platform == :platform_win ? "Tab" : "Option"
       inv_key   = Sketchup.platform == :platform_win ? "Alt" : "Cmd"
       
       pivot_mode = BlendUp::Tools::SharedToolMenu.settings[:pivot_point] == :individual ? "Individual" : "Center"
       
       Sketchup.status_text =
         "Drag: Rotate | #{cycle_key}/Arrows: Lock Axis | Down: Free | Shift: 5°/Slow | #{inv_key}(Hold): Invert Snap | Ctrl: Pivot(#{pivot_mode}) | R-Click: Menu"
    end

    def finish_tool
      # 1. Chốt lệnh bằng chuột: Dịch chuyển thật và hiện lại
      apply_preview(force: true)
      restore_visibility
      
      # 2. Đóng gói Operation an toàn
      commit_if_needed
      
      # 3. CHỈ khôi phục lại Selection khi Operation ĐÃ COMMIT xong
      if effective_ghost_mode? && @selection
        valid_sel = @selection.select(&:valid?)
        Sketchup.active_model.selection.add(valid_sel) unless valid_sel.empty?
      end
      
      # KHÔNG THOÁT TOOL: Chuyển sang chờ nhập số
      @state = :waiting_for_input
      Sketchup.status_text = "Type Value to adjust angle. Click to finish."
      Sketchup.vcb_label = "Angle"
    end

    def commit_if_needed
      return if @committed
      Sketchup.active_model.commit_operation
      @committed = true
      BlendUp::Tools.operation_in_progress = false
    end

    def abort_if_needed
      return if @committed
      @committed = true
      Sketchup.active_model.abort_operation
      BlendUp::Tools.operation_in_progress = false

      # 1. Hiện lại vật thể
      restore_visibility

      # 2. Phục hồi Selection sau khi đã abort xong
      if effective_ghost_mode? && @selection
        valid_sel = @selection.select(&:valid?)
        Sketchup.active_model.selection.add(valid_sel) unless valid_sel.empty?
      end
    end

    def axis_color
      @axis == :custom ? "magenta" : AxisLockController::AXIS_COLORS[@axis]
    end

    def draw_axis_guide_line(view, axis)
      return unless Geometry::ScreenMath.in_front_of_camera?(view, @pivot)
      return unless axis
      scale = view.pixels_to_model(AxisLockController::GUIDE_SAMPLE_PIXELS, @pivot)
      return if scale.nil? || scale <= 0
      offset_pt = @pivot.offset(axis, scale)
      return unless Geometry::ScreenMath.in_front_of_camera?(view, offset_pt)
      center_2d = view.screen_coords(@pivot)
      edge_2d = view.screen_coords(offset_pt)
      dx = edge_2d.x - center_2d.x
      dy = edge_2d.y - center_2d.y
      length = Math.hypot(dx, dy)
      return if length < AxisLockController::MIN_SCREEN_AXIS_LENGTH
      dx /= length
      dy /= length
      radius = Math.hypot(view.vpwidth, view.vpheight)
      p1 = Geom::Point3d.new(center_2d.x - dx * radius, center_2d.y - dy * radius, 0)
      p2 = Geom::Point3d.new(center_2d.x + dx * radius, center_2d.y + dy * radius, 0)
      view.line_stipple = "-"
      view.line_width = 1
      view.drawing_color = axis_color
      view.draw2d(GL_LINES, [p1, p2])
    end

    def draw_guide_circle(view, axis)
      return unless Geometry::ScreenMath.in_front_of_camera?(view, @pivot)
      points = circle_points(@pivot, axis, @guide_radius)
      view.line_stipple = "."
      view.line_width = 1
      view.drawing_color = axis_color
      view.draw(GL_LINE_LOOP, points)
    end

    def draw_angle_label(view, angle)
      degrees = (angle * 180.0 / Math::PI).abs
      degrees = 360.0 - degrees if degrees > 180.0
      pt = Geom::Point3d.new((@last_x || 0) + 14, (@last_y || 0) - 14, 0)
      view.draw_text(pt, format("%.1f°", degrees), { :font => "Arial", :size => 11, :bold => true, :color => "white" })
    end

    def circle_points(center, axis, radius, segments = 96)
      helper = axis.parallel?(Z_AXIS) ? X_AXIS : Z_AXIS
      u = axis.cross(helper).normalize
      v = axis.cross(u).normalize
      (0..segments).map do |i|
        theta = 2 * Math::PI * i / segments
        center.offset(u, radius * Math.cos(theta)).offset(v, radius * Math.sin(theta))
      end
    end
  end

    def self.activate_rotate_tool
      # FIX CRASH: Chặn khởi tạo Rotate nếu tool Grab/Move cũ chưa dọn dẹp xong
      return if BlendUp::Tools.operation_in_progress == true
      Sketchup.active_model.select_tool(RotateTool.new)
    end

    unless file_loaded?(__FILE__)
      file_loaded(__FILE__)
    end
  end
end