module BlendUp
  module Tools

    require_relative "Tools/grab_tool"
    require_relative "Tools/duplicate_tool"
    require_relative "Tools/rotate_tool"
    require_relative "Tools/add_primitive_tool"
    require_relative "send_blender"

    unless file_loaded?(__FILE__)

      grab_cmd = UI::Command.new("Grab | Free Move") do
      BlendUp::Tools.activate_grab_tool
      end

      grab_cmd.small_icon = File.join(__dir__, "icons", "grab.svg")
      grab_cmd.large_icon = File.join(__dir__, "icons", "grab.svg")
      grab_cmd.tooltip = "Grab"
      grab_cmd.status_bar_text = "Move selected objects like Blender"

      duplicate_cmd = UI::Command.new("Duplicate | Grab") do
        BlendUp::Tools.activate_duplicate_tool
      end
      duplicate_cmd.small_icon = File.join(__dir__, "icons", "duplicate.svg")
      duplicate_cmd.large_icon = File.join(__dir__, "icons", "duplicate.svg")
      duplicate_cmd.tooltip = "Duplicate"
      duplicate_cmd.status_bar_text = "Duplicate selected objects and move the copy like Blender"

      # --- MỚI: Command cho Add Cube ---
      primitive_cmd = UI::Command.new("Add Primitive") do
  BlendUp::Tools.activate_add_primitive_tool
end
primitive_cmd.small_icon = File.join(__dir__, "icons", "cube.svg") # Dùng icon tương ứng
primitive_cmd.large_icon = File.join(__dir__, "icons", "cube.svg")
primitive_cmd.tooltip = "Add Cube/Sphere"
primitive_cmd.status_bar_text = "Add a primitive and grab it"
      # --------------------------------

      rotate_cmd = UI::Command.new("Free Rotate") do
        BlendUp::Tools.activate_rotate_tool
      end
      rotate_cmd.small_icon = File.join(__dir__, "icons", "rotate.svg")
      rotate_cmd.large_icon = File.join(__dir__, "icons", "rotate.svg")
      rotate_cmd.tooltip = "Rotate"
      rotate_cmd.status_bar_text = "Rotate selected objects like Blender"

      export_cmd = UI::Command.new("Save Selection") do
        BlendUp::Export.save_selection
      end
      export_cmd.small_icon = File.join(__dir__, "icons", "export.svg")
      export_cmd.large_icon = File.join(__dir__, "icons", "export.svg")
      export_cmd.tooltip = "Save Selection"
      export_cmd.status_bar_text = "Save selected objects to SKP file"

      toolbar = UI::Toolbar.new("BlendUp")

      toolbar.add_item(grab_cmd)
      toolbar.add_item(duplicate_cmd)
      toolbar.add_item(primitive_cmd)
      toolbar.add_item(rotate_cmd)
      toolbar.add_item(export_cmd)

      toolbar.restore
      
      menu = UI.menu("Extensions").add_submenu("BlendUp")
      menu.add_item(grab_cmd)
      menu.add_item(duplicate_cmd)
      menu.add_item(primitive_cmd)
      menu.add_item(rotate_cmd)
      menu.add_item(export_cmd)
      menu.add_separator
      menu.add_item("Set Save Path") do
        BlendUp::Export.set_save_path
      end

      file_loaded(__FILE__)
    end
  end
end