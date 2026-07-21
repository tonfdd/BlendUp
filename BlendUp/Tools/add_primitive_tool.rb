require_relative "grab_tool"

module BlendUp
module Tools
  def self.activate_add_primitive_tool
    return if BlendUp::Tools.operation_in_progress

    prompts = ["Chọn khối hình: "]
    defaults = ["Cube"]
    choices = ["Cube|Sphere|Plane"] 
    
    input = UI.inputbox(prompts, defaults, choices, "BlendUp Primitive")
    return unless input 

    type = input[0]
    model = Sketchup.active_model
    original_selection = model.selection.to_a

    model.start_operation("Add #{type}", true, true)

    group = model.active_entities.add_group
    
    if type == "Cube"
      half = 0.5.m
      pt1 = Geom::Point3d.new(-half, -half, 0)
      pt2 = Geom::Point3d.new(half, -half, 0)
      pt3 = Geom::Point3d.new(half, half, 0)
      pt4 = Geom::Point3d.new(-half, half, 0)
      
      face = group.entities.add_face(pt1, pt2, pt3, pt4)
      if face.normal.z > 0
        face.pushpull(1.m)
      else
        face.pushpull(-1.m)
      end

    elsif type == "Sphere"
      center = Geom::Point3d.new(0, 0, 0.5.m)
      profile_edges = group.entities.add_circle(center, [0, 1, 0], 0.5.m)
      face = group.entities.add_face(profile_edges)
      
      path_edges = group.entities.add_circle(center, [0, 0, 1], 0.5.m)
      face.followme(path_edges)

    elsif type == "Plane"
      half = 0.5.m
      pt1 = Geom::Point3d.new(-half, -half, 0)
      pt2 = Geom::Point3d.new(half, -half, 0)
      pt3 = Geom::Point3d.new(half, half, 0)
      pt4 = Geom::Point3d.new(-half, half, 0)
      
      group.entities.add_face(pt1, pt2, pt3, pt4)
    end

    model.selection.clear
    model.selection.add(group)
    model.commit_operation

    # GỌI GRABTOOL VỚI ALLOW_ARRAY = FALSE
    model.select_tool(
      GrabTool.new(
        merge_with_previous: true,
        restore_selection_on_cancel: original_selection,
        initial_jump: true,
        allow_array: false
      )
    )
  end

  unless file_loaded?(__FILE__)
    file_loaded(__FILE__)
  end
end
end