require_relative "../geometry/screen_math"
require_relative "snap_locator"
require_relative "axis_lock_controller"
require_relative "shared_tool_menu"
require_relative "ghost_engine"

module BlendUp
module Tools
  class GrabTool
    include SharedToolMenu
    include GhostEngine

    CURSOR_SVG = File.join(File.dirname(File.dirname(__FILE__)), "Icons", "cursor_grab.svg")

    # FIX CRASH ruby320.dll: không được raycast (ground snap) ngay sau activate.
    # Phải chờ qua khoảng warmup này mới bắt đầu auto-snap xuống nền.
    SNAP_WARMUP_SECONDS = 0.2

    def initialize(merge_with_previous: false, restore_selection_on_cancel: nil, initial_jump: false, allow_array: false)
      @merge_with_previous = merge_with_previous
      @restore_selection_on_cancel = restore_selection_on_cancel
      @initial_jump = initial_jump
      
      @state = :moving 
      @allow_array = allow_array
      @array_entities = []

      @cmd_alt_pressed = false
      @shift_pressed = false
      
      @candidate_face = nil
      @candidate_face_transform = nil

      @ghost_triangles = []
      @real_is_visible = true
      @current_base_point = nil
    end

    def effective_snap_enabled?
      # Giữ Cmd(Mac) hoặc Alt(Win) sẽ đảo ngược (invert) trạng thái Snap hiện tại
      !!(BlendUp::Tools::SharedToolMenu.settings[:snap_enabled] ^ @cmd_alt_pressed)
    end

    def effective_align_to_face?
      # Giữ Shift khi đang bật Snap sẽ kích hoạt Align Rotate
      base_align = BlendUp::Tools::SharedToolMenu.settings[:align_to_face]
      !!(base_align || (effective_snap_enabled? && @shift_pressed))
    end

    def effective_ghost_mode?
      BlendUp::Tools::SharedToolMenu.settings[:ghost_mode]
    end

    def effective_ground_snap?
      BlendUp::Tools::SharedToolMenu.settings[:ground_snap]
    end

    # Khi Ground Snap đang bật, khoá mặt phẳng free-drag về ngang (XY) để
    # Z chỉ do apply_ground_snap (raycast) quyết định, tránh giằng co giữa
    # 2 nguồn Z (free-drag theo camera vs. raycast xuống nền).
    def free_plane_normal(view)
      effective_ground_snap? ? Z_AXIS : view.camera.direction
    end

    # FIX CRASH ruby320.dll: chỉ cho phép ground snap raycast sau khi qua warmup.
    def ground_snap_warmed_up?
      @activated_at && (Time.now - @activated_at) >= SNAP_WARMUP_SECONDS
    end

    def activate
      model = Sketchup.active_model
      if @committed && @selection
        model.select_tool(nil)
        return
      end
      @committed = true
      @selection = model.selection.to_a
      if @selection.empty?
        UI.messagebox("Hãy chọn đối tượng trước khi dùng Move.")
        model.select_tool(nil)
        return
      end

      bb = Geom::BoundingBox.new
      @selection.each { |ent| bb.add(ent.bounds) }
      @pivot = bb.center
      @bbox = bb 
      @bb_diagonal = bb.diagonal
      @current_base_point = @pivot

      # BỨC TƯỜNG 1: Kiểm tra độ nặng để chống treo máy khi khởi động.
      # Nếu Ghost Mode đang bật thì gộp luôn bước gom điểm ghost vào CÙNG một
      # lượt duyệt cây (thay vì duyệt riêng 2 lần) để đỡ khựng máy với model nặng.
      if effective_ghost_mode?
        @is_too_heavy, @ghost_triangles = analyze_ghost_geometry(@selection, 200000)
      else
        @is_too_heavy = check_heavy(@selection, 200000)
      end

      @original_transforms = {}
      @original_bottom_centers = {} 
      
      @selection.each do |ent| 
        @original_transforms[ent] = ent.transformation 
        if ent.respond_to?(:definition)
          local_bb = ent.definition.bounds
          local_bc = Geom::Point3d.new(local_bb.center.x, local_bb.center.y, local_bb.min.z)
          @original_bottom_centers[ent] = local_bc.transform(ent.transformation)
        else
          ent_bb = ent.bounds
          @original_bottom_centers[ent] = Geom::Point3d.new(ent_bb.center.x, ent_bb.center.y, ent_bb.min.z)
        end
      end

      first_ent = @selection.find(&:valid?)
      if first_ent
        @bottom_center = @original_bottom_centers[first_ent]
      else
        @bottom_center = Geom::Point3d.new(@pivot.x, @pivot.y, bb.min.z)
      end

      @axis_lock = AxisLockController.new(@pivot, initial_jump: @initial_jump)
      @snap = SnapLocator.new(@selection, @original_transforms)
      @activated_at = Time.now

      @move_vector = Geom::Vector3d.new(0, 0, 0)
      @last_x = nil
      @last_y = nil
      @mouse_move_count = 0 

      @speed_mode = :normal
      @speed_base_vector = Geom::Vector3d.new(0, 0, 0)
      @speed_base_raw = Geom::Vector3d.new(0, 0, 0)
      @speed_needs_rebase = false

      model.start_operation("Move", true, false, @merge_with_previous)
      
      if effective_ghost_mode?
        @selection.each { |e| e.hidden = true if e.valid? }
        model.selection.clear
        @real_is_visible = false
      end

      @committed = false
      BlendUp::Tools.operation_in_progress = true
      Sketchup.vcb_label = "Distance"
      Sketchup.vcb_value = ""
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

    def deactivate(view)
      abort_if_needed
      
      @ghost_triangles.clear if @ghost_triangles 
      @selection = nil
      
      view.tooltip = ""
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
        @state = :moving
        perform_axis_switch(:free, view)
        update_from_last_position(view)
        update_status_text
        view.invalidate
        return
      end

      return if @committed
      abort_if_needed
      Sketchup.active_model.select_tool(nil)
      view.invalidate
    end

    def enter_face_picking_mode(view)
      @state = :picking_face
      @candidate_face = nil
      @move_vector = Geom::Vector3d.new(0, 0, 0)
      @axis_lock.set_final_vector(@move_vector)
      @speed_needs_rebase = true
      apply_preview
      Sketchup.status_text = "Click a face to lock movement to its plane. Press ESC / DOWN to cancel."
      view.invalidate
    end

    def onMouseMove(flags, x, y, view)
      return if @state == :waiting_for_input

      @mouse_move_count ||= 0
      @mouse_move_count += 1
      return if @mouse_move_count <= 3

      @last_x, @last_y = x, y
      @axis_lock.update_position(x, y)

      @shift_pressed = (flags & MK_SHIFT == MK_SHIFT)

      if @state == :picking_face
        update_custom_axis_candidate(view, x, y)
        view.invalidate
        return
      end

      update_from_last_position(view)
      view.invalidate
    end

    def onLButtonDown(_flags, _x, _y, _view)
      if @state == :waiting_for_input
        Sketchup.active_model.select_tool(nil)
      elsif @state == :picking_face
        if @candidate_face
          normal = @candidate_face.normal.transform(@candidate_face_transform).normalize
          @axis_lock.set_custom_axis(normal)
          @state = :moving
          perform_axis_switch(:custom_plane, _view)
          update_from_last_position(_view) 
          update_status_text
        else
          @state = :moving
          perform_axis_switch(:free, _view)
          update_from_last_position(_view)
          update_status_text
        end
      else
        finish_tool
      end
    end

    def auto_lock_key?(key)
      if Sketchup.platform == :platform_win
        key == 9 # Tab trên Windows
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

    def onKeyDown(key, repeat, flags, view)
      return false if @state == :waiting_for_input
      handled = true
      
      if auto_lock_key?(key)
        toggle_axis_via_screen_drag(view) if repeat.to_i <= 1 && @state != :picking_face
      elsif invert_snap_key?(key)
        @cmd_alt_pressed = true
        @snap.reset! unless effective_snap_enabled?
        update_from_last_position(view) unless @state == :picking_face
      elsif key == VK_CONTROL 
        if repeat.to_i <= 1
          bases = [:closest_corner, :selection_center, :bottom_center]
          current = BlendUp::Tools::SharedToolMenu.settings[:snap_base] || :closest_corner
          idx = bases.index(current) || 0
          next_base = bases[(idx + 1) % bases.length]
          
          BlendUp::Tools::SharedToolMenu.settings[:snap_base] = next_base
          @snap.reset!
          update_from_last_position(view) unless @state == :picking_face
        end
      elsif key == VK_SHIFT   
        @shift_pressed = true
        update_from_last_position(view) unless @state == :picking_face
      else
        case key
        when VK_UP      then perform_axis_switch(:z, view) unless @state == :picking_face
        when VK_LEFT    then perform_axis_switch(:x, view) unless @state == :picking_face
        when VK_RIGHT   then perform_axis_switch(:y, view) unless @state == :picking_face
        when VK_DOWN    
          if @state == :picking_face
            @state = :moving
            perform_axis_switch(:free, view)
            update_from_last_position(view)
            update_status_text
          else
            perform_axis_switch(:free, view)
          end
        else
          handled = false
        end
      end
      
      view.invalidate
      handled
    end

    def onKeyUp(key, repeat, flags, view)
      return false if @state == :waiting_for_input
      handled = true
      
      if invert_snap_key?(key)
        @cmd_alt_pressed = false
        @snap.reset! unless effective_snap_enabled?
        update_from_last_position(view) unless @state == :picking_face
      elsif key == VK_SHIFT   
        @shift_pressed = false
        update_from_last_position(view) unless @state == :picking_face
      else 
        handled = false
      end
      
      view.invalidate
      handled
    end

    def onUserText(text, view)
      dir = if @axis_lock.free?
              @move_vector.length > 0.0001 ? @move_vector.normalize : Geom::Vector3d.new(1, 0, 0)
            else
              @axis_lock.axis_direction
            end

      if @state == :waiting_for_input
        if @allow_array
          if text =~ /^[xX\*](\d+)$/
            generate_array(:multiply, $1.to_i)
            return
          elsif text =~ /^\/(\d+)$/
            generate_array(:divide, $1.to_i)
            return
          end
        end

        value = text.to_l rescue nil
        return unless value

        new_vector = dir.clone
        new_vector.length = value.to_f
        new_vector.reverse! if @move_vector && @move_vector.length > 0.0001 && @move_vector.dot(dir) < 0

        delta_vector = new_vector - @move_vector
        @move_vector = new_vector

        Sketchup.active_model.start_operation("Update Move", true, false, true)
        @array_entities.each { |e| e.erase! if e.valid? }
        @array_entities.clear
        tr = Geom::Transformation.translation(delta_vector)
        @selection.each { |ent| ent.transformation = tr * ent.transformation if ent.valid? }
        Sketchup.active_model.commit_operation
        Sketchup.vcb_value = @move_vector.length.to_l.to_s
        return
      end

      value = text.to_l rescue nil
      return unless value

      vector = dir.clone
      vector.length = value.to_f
      vector.reverse! if @move_vector && @move_vector.length > 0.0001 && @move_vector.dot(dir) < 0

      @move_vector = vector
      @axis_lock.set_final_vector(@move_vector)
      
      apply_preview(force: true)
      finish_tool
    end

    def draw(view)
      return if @state == :waiting_for_input

      # VẼ KHỐI GHOST X-RAY KHI ĐANG DI CHUYỂN
      if effective_ghost_mode? && !@real_is_visible && @move_vector
        tr = Geom::Transformation.translation(@move_vector)
        
        # TÍNH TOÁN ALIGN ROTATE CHO KHỐI GHOST
        normal = @snap.current_normal
        if effective_align_to_face? && normal
          first_ent = @selection.find(&:valid?)

          if first_ent
            orig_tr_first = @original_transforms[first_ent]
            rot_axis, rot_angle = align_rotation(orig_tr_first.zaxis, normal, orig_tr_first.xaxis)

            # Kết hợp góc xoay vào ma trận Translation nếu có thay đổi
            if rot_angle > 0.0
              rot_pivot = @bottom_center.offset(@move_vector)
              tr_rot = Geom::Transformation.rotation(rot_pivot, rot_axis, rot_angle)
              tr = tr_rot * tr
            end
          end
        end

        if @is_too_heavy
          view.drawing_color = "purple"
          view.line_width = 2
          corners = (0..7).map { |i| @bbox.corner(i).transform(tr) }
          view.draw(GL_LINES,
            corners[0], corners[1], corners[1], corners[3], corners[3], corners[2], corners[2], corners[0],
            corners[4], corners[5], corners[5], corners[7], corners[7], corners[6], corners[6], corners[4],
            corners[0], corners[4], corners[1], corners[5], corners[2], corners[6], corners[3], corners[7]
          )
        elsif @ghost_triangles.any?
          view.drawing_color = Sketchup::Color.new(255, 128, 0, 180) # Tăng độ rõ nét
          view.line_width = 1
          trans_lines = @ghost_triangles.map { |pt| pt.transform(tr) } # Tr trong rotate là tr_rot
          trans_lines.each_slice(3000) { |chunk| view.draw(GL_LINES, chunk) }
        end
      end

      if @state == :picking_face && @candidate_face && @custom_axis_ip && @custom_axis_ip.valid?
        begin
          center = @custom_axis_ip.position
          if Geometry::ScreenMath.in_front_of_camera?(view, center)
            normal = @candidate_face.normal.transform(@candidate_face_transform).normalize
            axes = normal.axes 
            u_axis = axes[0]
            v_axis = axes[1]
            half_size = @bb_diagonal ? (@bb_diagonal / 2.0) : view.pixels_to_model(50, center)
            p1 = center.offset(u_axis, -half_size).offset(v_axis, -half_size)
            p2 = center.offset(u_axis,  half_size).offset(v_axis, -half_size)
            p3 = center.offset(u_axis,  half_size).offset(v_axis,  half_size)
            p4 = center.offset(u_axis, -half_size).offset(v_axis,  half_size)
            points = [p1, p2, p3, p4]

            view.drawing_color = Sketchup::Color.new(255, 0, 255, 32)
            view.draw(GL_POLYGON, points)
            view.line_width = 2
            view.line_stipple = "-" 
            view.drawing_color = "magenta"
            view.draw(GL_LINE_LOOP, points)
            view.line_stipple = ""
            view.draw(GL_LINES, [center, center.offset(normal, half_size)])
          end
        rescue
        end
      end

      if @state == :moving && @axis_lock.axis == :custom_plane
        begin
          center = @bottom_center.offset(@move_vector)
          if Geometry::ScreenMath.in_front_of_camera?(view, center)
            normal = @axis_lock.axis_direction
            axes = normal.axes 
            u_axis = axes[0]
            v_axis = axes[1]
            half_size = @bb_diagonal ? (@bb_diagonal / 2.0) : view.pixels_to_model(50, center)
            p1 = center.offset(u_axis, -half_size).offset(v_axis, -half_size)
            p2 = center.offset(u_axis,  half_size).offset(v_axis, -half_size)
            p3 = center.offset(u_axis,  half_size).offset(v_axis,  half_size)
            p4 = center.offset(u_axis, -half_size).offset(v_axis,  half_size)
            points = [p1, p2, p3, p4]

            view.drawing_color = Sketchup::Color.new(255, 0, 255, 32)
            view.draw(GL_POLYGON, points)
            view.line_width = 2
            view.line_stipple = "-" 
            view.drawing_color = "magenta"
            view.draw(GL_LINE_LOOP, points)
          end
        rescue
        end
      end

      return if @axis_lock.first_move?
      @axis_lock.draw_guide(view)

      if effective_snap_enabled?
        @snap.draw_default(view)

        # VẼ THÊM ĐƯỜNG DẪN TỪ ĐIỂM GỐC TỚI ĐIỂM SNAP
        if @current_base_point && @move_vector && @move_vector.valid? && @move_vector.length > 0.0001
          start_pt = @current_base_point
          end_pt = start_pt.offset(@move_vector)
          
          # Vẽ điểm bắt đầu (Base point marker)
          view.draw_points([start_pt], 6, 2, "black")
          
          # Vẽ đường nối đứt nét
          view.line_stipple = "-" 
          view.line_width = 2
          view.drawing_color = Sketchup::Color.new(50, 50, 50, 180) # Màu than đậm mờ
          view.draw(GL_LINES, [start_pt, end_pt])
        end
      end
    end

    private

    def update_custom_axis_candidate(view, x, y)
      @custom_axis_ip ||= Sketchup::InputPoint.new
      @custom_axis_ip.pick(view, x, y)
      
      if @custom_axis_ip.face
        @candidate_face = @custom_axis_ip.face
        @candidate_face_transform = @custom_axis_ip.transformation
        view.tooltip = "Click to Lock to this Face's Plane"
      else
        @candidate_face = nil
        view.tooltip = "Click to Cancel (Free Move)"
      end
    end

    def update_from_last_position(view)
      return unless @last_x && @last_y

      raw_vector = compute_raw_vector(view, @last_x, @last_y)

      if effective_snap_enabled?
        view.tooltip = @snap.tooltip.to_s
      else
        view.tooltip = ""
      end

      if raw_vector
        @move_vector = apply_speed_modifier(raw_vector)
        @axis_lock.set_final_vector(@move_vector)
        Sketchup.vcb_value = @move_vector.length.to_l.to_s
      end

      apply_ground_snap if effective_ground_snap? && ground_snap_warmed_up?

      apply_preview
    end

    # GROUND AUTO-SNAP: cộng thêm offset Z (nếu raytest trúng nền) vào
    # @move_vector thô theo mouse, trước khi apply_preview áp transform thật
    # lên entity. Không xử lý xoay, chỉ dịch theo Z, giữ nguyên orientation.
    def apply_ground_snap
      return unless @move_vector

      tr_move = Geom::Transformation.translation(@move_vector)
      offset = @snap.ground_snap_offset(@selection, tr_move)
      return unless offset

      @move_vector = Geom::Vector3d.new(@move_vector.x, @move_vector.y, @move_vector.z + offset)
      Sketchup.vcb_value = @move_vector.length.to_l.to_s
    end

    # So sánh trục Z gốc (local_z) với normal cần align tới, trả về
    # [rot_axis, rot_angle] để xoay local_z về trùng normal. Dùng chung cho
    # ghost preview (draw) và cả 2 nhánh individual/group của apply_preview,
    # thay vì lặp lại y hệt công thức này ở 3 nơi.
    def align_rotation(local_z, normal, fallback_axis)
      if !local_z.parallel?(normal)
        [local_z.cross(normal), local_z.angle_between(normal)]
      elsif !local_z.samedirection?(normal)
        [fallback_axis, Math::PI]
      else
        [nil, 0.0]
      end
    end

    def apply_preview(force: false)
      return if effective_ghost_mode? && !force

      tr_move = Geom::Transformation.translation(@move_vector)

      normal = @snap.current_normal
      align_active = effective_align_to_face? && normal
      is_individual = (BlendUp::Tools::SharedToolMenu.settings[:pivot_point] == :individual)

      if !align_active
        @selection.each do |ent|
          next unless ent.valid?
          ent.transformation = tr_move * @original_transforms[ent]
        end
        return
      end

      if is_individual
        @selection.each do |ent|
          next unless ent.valid?
          orig_tr = @original_transforms[ent]
          rot_axis, rot_angle = align_rotation(orig_tr.zaxis, normal, orig_tr.xaxis)

          if rot_angle > 0.0
            ent_bottom_center = @original_bottom_centers[ent].offset(@move_vector)
            tr_rot = Geom::Transformation.rotation(ent_bottom_center, rot_axis, rot_angle)
            ent.transformation = tr_rot * tr_move * orig_tr
          else
            ent.transformation = tr_move * orig_tr
          end
        end
      else
        first_ent = @selection.find(&:valid?)
        return unless first_ent
        
        orig_tr_first = @original_transforms[first_ent]
        rot_axis, rot_angle = align_rotation(orig_tr_first.zaxis, normal, orig_tr_first.xaxis)

        if rot_angle > 0.0
          rot_pivot = @bottom_center.offset(@move_vector)
          tr_rot = Geom::Transformation.rotation(rot_pivot, rot_axis, rot_angle)
          tr_combined = tr_rot * tr_move
          
          @selection.each do |ent|
            next unless ent.valid?
            ent.transformation = tr_combined * @original_transforms[ent]
          end
        else
          @selection.each do |ent|
            next unless ent.valid?
            ent.transformation = tr_move * @original_transforms[ent]
          end
        end
      end
    end

    def generate_array(type, count)
      return if count <= 1
      model = Sketchup.active_model

      model.start_operation("Array", true, false, true)

      @array_entities.each { |e| e.erase! if e.valid? }
      @array_entities.clear

      target_entities = model.active_entities

      if type == :multiply
        (1...count).each do |i|
          offset_vector = Geom::Vector3d.new(@move_vector.x * i, @move_vector.y * i, @move_vector.z * i)
          tr_offset = Geom::Transformation.translation(offset_vector)
          
          @selection.each do |ent|
            next unless ent.valid? && ent.respond_to?(:definition)
            new_inst = target_entities.add_instance(ent.definition, tr_offset * ent.transformation)
            new_inst.layer = ent.layer
            new_inst.material = ent.material
            new_inst.hidden = ent.hidden?
            @array_entities << new_inst
          end
        end
      elsif type == :divide
        (1...count).each do |i|
          fraction = i.to_f / count
          offset_vector = Geom::Vector3d.new(
            @move_vector.x * (fraction - 1),
            @move_vector.y * (fraction - 1),
            @move_vector.z * (fraction - 1)
          )
          tr_offset = Geom::Transformation.translation(offset_vector)
          
          @selection.each do |ent|
            next unless ent.valid? && ent.respond_to?(:definition)
            new_inst = target_entities.add_instance(ent.definition, tr_offset * ent.transformation)
            new_inst.layer = ent.layer
            new_inst.material = ent.material
            new_inst.hidden = ent.hidden?
            @array_entities << new_inst
          end
        end
      end

      model.commit_operation
      Sketchup.vcb_value = "#{type == :multiply ? 'x' : '/'}#{count}"
    end

    def compute_raw_vector(view, x, y)
      snap_pt = @snap.pick(view, x, y, 
        enabled: effective_snap_enabled?, 
        is_ghost_mode: effective_ghost_mode?
      )
      
      if effective_align_to_face?
        base_type = :bottom_center
      else
        base_type = BlendUp::Tools::SharedToolMenu.settings[:snap_base]
      end

      # Lưu lại điểm gốc thực tế để hiển thị tia (Line)
      @current_base_point = case base_type
             when :selection_center then @pivot
             when :bottom_center then @bottom_center
             else @snap.find_closest_corner(snap_pt, @pivot) || @pivot
             end
             
      base = @current_base_point

      if @axis_lock.free?
        if snap_pt
          @axis_lock.mark_moved!
          if @axis_lock.axis == :custom_plane
            vector = snap_pt - base
            normal = @axis_lock.axis_direction
            proj_length = vector.dot(normal)
            proj_vector = Geom::Vector3d.new(normal.x * proj_length, normal.y * proj_length, normal.z * proj_length)
            return vector - proj_vector
          else
            return snap_pt - base
          end
        end

        pt_plane = if @axis_lock.axis == :custom_plane
                     Geometry::ScreenMath.plane_intersection(view, x, y, @pivot, @axis_lock.axis_direction)
                   else
                     Geometry::ScreenMath.plane_intersection(view, x, y, @pivot, free_plane_normal(view))
                   end
                   
        return nil unless pt_plane
        @axis_lock.vector_for_free_drag(pt_plane)
      else
        axis = @axis_lock.axis_direction
        
        if snap_pt
          dist = (snap_pt - base).dot(axis)
          @axis_lock.mark_moved!
          return Geom::Vector3d.new(axis.x * dist, axis.y * dist, axis.z * dist)
        end

        pt = Geometry::ScreenMath.closest_point_on_axis(view, x, y, @pivot, axis)
        return nil unless pt
        @axis_lock.vector_for_axis_drag(pt)
      end
    end

    def toggle_axis_via_screen_drag(view)
      if @axis_lock.free?
        target = Geometry::ScreenMath.best_matching_axis(
          view, @pivot, @pivot.offset(@move_vector), AxisLockController::AXIS_VECTORS
        )
        perform_axis_switch(target, view)
      else
        perform_axis_switch(:free, view)
      end
    end

    def perform_axis_switch(new_axis, view)
      if @axis_lock.switch_axis(new_axis, view, plane_normal: free_plane_normal(view))
        @move_vector = @axis_lock.move_vector
        @speed_needs_rebase = true
        apply_preview
        update_status_text
      end
    end

    def apply_speed_modifier(raw_vector)
      if effective_snap_enabled? && @snap.snapped?
        @speed_needs_rebase = true 
        return raw_vector
      end

      mode = (@shift_pressed && !effective_snap_enabled?) ? :precise : :normal

      if mode != @speed_mode || @speed_needs_rebase
        @speed_base_vector = @move_vector.clone
        @speed_base_raw = raw_vector.clone
        @speed_mode = mode
        @speed_needs_rebase = false
      end

      factor = (mode == :precise) ? 0.10 : 1.0
      delta = raw_vector - @speed_base_raw
      @speed_base_vector + Geometry::ScreenMath.scale_vector(delta, factor)
    end

    def finish_tool
      apply_preview(force: true)
      restore_visibility 
  
      commit_if_needed
  
      if effective_ghost_mode? && @selection
        valid_sel = @selection.select(&:valid?)
        Sketchup.active_model.selection.add(valid_sel) unless valid_sel.empty?
      end
  
      @state = :waiting_for_input
      if @allow_array
        Sketchup.status_text = "Type Value, xN, or /N. Click to finish."
        Sketchup.vcb_label = "Distance / Array"
      else
        Sketchup.status_text = "Type Value to adjust distance. Click to finish."
        Sketchup.vcb_label = "Distance"
      end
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
      model = Sketchup.active_model
      model.abort_operation
      BlendUp::Tools.operation_in_progress = false

      restore_visibility

      if effective_ghost_mode? && @selection
        valid_sel = @selection.select(&:valid?)
        Sketchup.active_model.selection.add(valid_sel) unless valid_sel.empty?
      end

      if @restore_selection_on_cancel
        model.start_operation("Duplicate", true, false, true)
        @selection.each { |ent| ent.erase! if ent.valid? }
        model.commit_operation
        model.selection.clear
        model.selection.add(@restore_selection_on_cancel)
      end
    end

    def update_status_text
      lock_key = Sketchup.platform == :platform_win ? "Tab" : "Option"
      inv_key  = Sketchup.platform == :platform_win ? "Alt" : "Cmd"
      
      Sketchup.status_text =
        "Drag: Move | #{lock_key}: Auto Lock Axis | #{inv_key}(Hold): Invert Snap | Shift: Slow/Align | Ctrl: Cycle Snap Base | Down: Free"
    end
  end

  def self.activate_grab_tool
    return if BlendUp::Tools.operation_in_progress == true

    Sketchup.active_model.select_tool(GrabTool.new)
  end

  unless file_loaded?(__FILE__)
    file_loaded(__FILE__)
  end
end
end