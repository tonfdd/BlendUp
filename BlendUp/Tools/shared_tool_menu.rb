module BlendUp
  module Tools
    module SharedToolMenu
      # Cấu hình mặc định, lưu ở cấp độ module để nhớ cài đặt cũ
      @settings = {
        snap_enabled: false,
        snap_base: :closest_corner,
        align_to_face: false,
        pivot_point: :median,
        angle_snap: false,
        # Tự động bật Ghost Mode nếu là Windows để chống crash/lag, Mac thì tắt
        ghost_mode: (Sketchup.platform == :platform_win),
        # Tự động "thả" preview xuống chạm nền bên dưới khi grab (raycast theo Z)
        ground_snap: false
      }

      class << self
        attr_accessor :settings
      end

      # Hàm tự động kích hoạt khi người dùng click chuột phải vào Viewport
      def getMenu(menu, flags = 0, x = 0, y = 0, view = nil)
        view ||= Sketchup.active_model.active_view
        settings = BlendUp::Tools::SharedToolMenu.settings

        # 0. GHOST MODE (Bật/Tắt nóng tính năng chống giật lag)
        id_ghost = menu.add_item("Ghost Mode (Performance)") do
          settings[:ghost_mode] = !settings[:ghost_mode]
          # Bắn tín hiệu về Tool đang chạy để nó lập tức tàng hình/hiện hình
          self.on_ghost_mode_toggled(view) if self.respond_to?(:on_ghost_mode_toggled)
        end
        menu.set_validation_proc(id_ghost) { settings[:ghost_mode] ? MF_CHECKED : MF_UNCHECKED }

        menu.add_separator

        # 1. LOCK TO FACE
        if self.respond_to?(:enter_face_picking_mode)
          menu.add_item("Lock to Face") do
            self.enter_face_picking_mode(view)
          end
          menu.add_separator
        end

        # 2. SNAP ON/OFF
        id_snap = menu.add_item("Enable Snapping") { 
          settings[:snap_enabled] = !settings[:snap_enabled]
        }
        menu.set_validation_proc(id_snap) { settings[:snap_enabled] ? MF_CHECKED : MF_UNCHECKED }

        menu.add_separator

        # 3. SNAP BASE
        base_menu = menu.add_submenu("Snap Base Point")
        
        id_base1 = base_menu.add_item("Closest Corner") { settings[:snap_base] = :closest_corner }
        base_menu.set_validation_proc(id_base1) { settings[:snap_base] == :closest_corner ? MF_CHECKED : MF_UNCHECKED }
        
        id_base2 = base_menu.add_item("Center of Selection") { settings[:snap_base] = :selection_center }
        base_menu.set_validation_proc(id_base2) { settings[:snap_base] == :selection_center ? MF_CHECKED : MF_UNCHECKED }

        id_base3 = base_menu.add_item("Bottom Center") { settings[:snap_base] = :bottom_center }
        base_menu.set_validation_proc(id_base3) { settings[:snap_base] == :bottom_center ? MF_CHECKED : MF_UNCHECKED }

        # 4. ALIGN TO FACE NORMAL
        id_align = menu.add_item("Align to Face Normal") { 
          settings[:align_to_face] = !settings[:align_to_face]
        }
        menu.set_validation_proc(id_align) { settings[:align_to_face] ? MF_CHECKED : MF_UNCHECKED }

        menu.add_separator

        # 5. PIVOT POINT
        pivot_menu = menu.add_submenu("Pivot Point (Transform Center)")
        
        id_pivot1 = pivot_menu.add_item("Median Point") { settings[:pivot_point] = :median }
        pivot_menu.set_validation_proc(id_pivot1) { settings[:pivot_point] == :median ? MF_CHECKED : MF_UNCHECKED }
        
        id_pivot2 = pivot_menu.add_item("Individual Origins") { settings[:pivot_point] = :individual }
        pivot_menu.set_validation_proc(id_pivot2) { settings[:pivot_point] == :individual ? MF_CHECKED : MF_UNCHECKED }

        menu.add_separator

        # 6. ANGLE SNAP
        id_angle = menu.add_item("Angle Snap (90° / 5° with Shift)") {
          settings[:angle_snap] = !settings[:angle_snap]
        }
        menu.set_validation_proc(id_angle) { settings[:angle_snap] ? MF_CHECKED : MF_UNCHECKED }

        menu.add_separator

        # 7. GROUND AUTO-SNAP (Tự động hạ vật xuống chạm nền bên dưới khi grab)
        id_ground = menu.add_item("Auto Drop to Ground") {
          settings[:ground_snap] = !settings[:ground_snap]
        }
        menu.set_validation_proc(id_ground) { settings[:ground_snap] ? MF_CHECKED : MF_UNCHECKED }

        return true
      end
    end
  end
end