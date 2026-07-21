module BlendUp
module Tools
  class AxisLockController
    AXIS_VECTORS = { :x => X_AXIS, :y => Y_AXIS, :z => Z_AXIS }
    AXIS_COLORS  = { :x => "red", :y => "green", :z => "blue", :free => "gray", :custom => "magenta", :custom_plane => "magenta" }
    AXIS_LABELS  = { :x => "X (Red)", :y => "Y (Green)", :z => "Z (Blue)", :free => "Free", :custom => "Custom Axis (Magenta)", :custom_plane => "Custom Plane (Magenta)" }

    GUIDE_SAMPLE_PIXELS    = 200  
    MIN_SCREEN_AXIS_LENGTH = 1.0  

    attr_reader :axis, :move_vector

    def initialize(pivot, initial_jump: false)
      @pivot = pivot
      @axis = :free
      @move_vector = Geom::Vector3d.new(0, 0, 0)
      @last_x = nil
      @last_y = nil
      @initial_jump = initial_jump
      
      @custom_axis_vector = nil 

      if @initial_jump
        @first_move = false
        @free_start_captured = true
        @free_start_pt = @pivot
        @start_offset = 0.0
      else
        @first_move = true
        @free_start_captured = false
        @free_start_pt = nil
        @start_offset = nil
      end
    end

    def free?
      @axis == :free || @axis == :custom_plane 
    end

    def first_move?
      @first_move
    end

    def update_position(x, y)
      @last_x, @last_y = x, y
    end

    def set_final_vector(vector)
      @move_vector = vector
    end

    def mark_moved!
      @first_move = false
    end
    
    def set_custom_axis(vector)
      @custom_axis_vector = vector.normalize
    end

    def axis_direction
      return @custom_axis_vector if @axis == :custom || @axis == :custom_plane
      AXIS_VECTORS[@axis] || free_direction
    end

    def free_direction
      @move_vector.length > 0 ? @move_vector.clone.normalize : X_AXIS
    end

    def vector_for_free_drag(pt_plane)
      unless @free_start_captured
        @free_start_pt = pt_plane
        @free_start_captured = true
        @first_move = false
        return Geom::Vector3d.new(0, 0, 0)
      end

      @first_move = false
      pt_plane - @free_start_pt
    end

    def vector_for_axis_drag(pt_on_axis)
      axis = axis_direction
      offset = (pt_on_axis - @pivot).dot(axis)

      if @first_move
        @start_offset = offset
        @first_move = false
        return Geom::Vector3d.new(0, 0, 0)
      end

      dist = offset - @start_offset
      Geom::Vector3d.new(axis.x * dist, axis.y * dist, axis.z * dist)
    end

    def switch_axis(new_axis, view, plane_normal: view.camera.direction)
      return false if new_axis == @axis

      if @initial_jump
        @axis = new_axis
        if @last_x && @last_y
          if free?
            pt = if @axis == :custom_plane
                   Geometry::ScreenMath.plane_intersection(view, @last_x, @last_y, @pivot, @custom_axis_vector)
                 else
                   Geometry::ScreenMath.plane_intersection(view, @last_x, @last_y, @pivot, plane_normal)
                 end
            @move_vector = pt - @pivot if pt
          else
            axis = axis_direction
            pt = Geometry::ScreenMath.closest_point_on_axis(view, @last_x, @last_y, @pivot, axis)
            if pt
              offset = (pt - @pivot).dot(axis)
              @move_vector = Geom::Vector3d.new(axis.x * offset, axis.y * offset, axis.z * offset)
              @start_offset = 0.0
            end
          end
          @first_move = false
        else
          @move_vector = Geom::Vector3d.new(0, 0, 0)
          @first_move = false
        end
        return true
      end

      if !free? && new_axis != :free && new_axis != :custom_plane
        @axis = :free
        if @last_x && @last_y && @free_start_captured
          pt = Geometry::ScreenMath.plane_intersection(view, @last_x, @last_y, @pivot, plane_normal)
          @move_vector = pt - @free_start_pt if pt
          @first_move = false
        end
      end

      old_move_vector = @move_vector.clone
      @axis = new_axis

      if @last_x && @last_y
        if free?
          if @free_start_captured
            pt = if @axis == :custom_plane
                   Geometry::ScreenMath.plane_intersection(view, @last_x, @last_y, @pivot, @custom_axis_vector)
                 else
                   Geometry::ScreenMath.plane_intersection(view, @last_x, @last_y, @pivot, plane_normal)
                 end

            if pt
              @free_start_pt = pt - old_move_vector
              @move_vector = old_move_vector
            end
            @first_move = false
          else
            @first_move = true
            @move_vector = Geom::Vector3d.new(0, 0, 0)
          end
        else
          axis = axis_direction
          pt = Geometry::ScreenMath.closest_point_on_axis(view, @last_x, @last_y, @pivot, axis)
          if pt
            current_offset = (pt - @pivot).dot(axis)
            desired_offset = old_move_vector.dot(axis)
            @start_offset = current_offset - desired_offset
            @move_vector = Geom::Vector3d.new(axis.x * desired_offset, axis.y * desired_offset, axis.z * desired_offset)
          end
          @first_move = false
        end
      else
        @first_move = true
        @move_vector = Geom::Vector3d.new(0, 0, 0)
      end

      true
    end

    def draw_guide(view)
      # FIX: BỎ QUA NẾU ĐANG LÀ TRỤC CUSTOM_PLANE ĐỂ KHÔNG VẼ ĐƯỜNG THẲNG
      return if @axis == :free || @axis == :custom_plane
      return unless Geometry::ScreenMath.in_front_of_camera?(view, @pivot)

      axis = axis_direction
      return unless axis

      scale = view.pixels_to_model(GUIDE_SAMPLE_PIXELS, @pivot)
      return if scale.nil? || scale <= 0

      offset_pt = @pivot.offset(axis, scale)
      return unless Geometry::ScreenMath.in_front_of_camera?(view, offset_pt)

      center_2d = view.screen_coords(@pivot)
      edge_2d   = view.screen_coords(offset_pt)

      dx = edge_2d.x - center_2d.x
      dy = edge_2d.y - center_2d.y
      length = Math.hypot(dx, dy)
      return if length < MIN_SCREEN_AXIS_LENGTH

      dx /= length
      dy /= length

      radius = Math.hypot(view.vpwidth, view.vpheight)
      p1 = Geom::Point3d.new(center_2d.x - dx * radius, center_2d.y - dy * radius, 0)
      p2 = Geom::Point3d.new(center_2d.x + dx * radius, center_2d.y + dy * radius, 0)

      view.line_stipple = "-"
      view.line_width = 1
      view.drawing_color = AXIS_COLORS[@axis]
      view.draw2d(GL_LINES, [p1, p2])
    end

    def status_label
      AXIS_LABELS[@axis]
    end
  end
end
end