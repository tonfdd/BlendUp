# BlendUP — Save Selection to SKP with Group Name Cleanup
# - Thay tính năng đổi tên bằng "xoá tên Group" theo yêu cầu
# - Quét trong selection (nếu có) hoặc toàn model; không đụng đến Component/Definition
# - Giữ nguyên khối "gom & lưu" như bản trước

module BlendUp
  module Export

    def self.set_save_path
      selected_path = UI.savepanel("Set Default Save Path", nil, "send_to_blender.skp")
      return UI.messagebox("Đường dẫn lưu không được thiết lập.") unless selected_path

      Sketchup.write_default("BlendUp", "DefaultPath", selected_path)
      UI.messagebox("Đường dẫn lưu đã được thiết lập: #{selected_path}")
    end

    def self.clear_group_names!(model)
      visited_defs = {}
      root_entity_sets(model).sum do |entities|
        clear_group_names_in(entities, visited_defs)
      end
    end

    def self.root_entity_sets(model)
      return [model.entities] if model.selection.empty?

      model.selection.grep(Sketchup::Drawingelement).map do |entity|
        entity.respond_to?(:entities) ? entity.entities : entity.parent.entities
      end.uniq
    end

    def self.clear_group_names_in(entities, visited_defs)
      count = 0

      entities.grep(Sketchup::Group).each do |group|
        next if group.deleted?
        unless group.locked?
          if group.name && !group.name.empty?
            group.name = ""
            count += 1
          end
        end
        count += clear_group_names_in(group.entities, visited_defs)
      end

      entities.grep(Sketchup::ComponentInstance).each do |instance|
        next if instance.deleted?
        definition = instance.definition
        next if visited_defs[definition]

        visited_defs[definition] = true
        count += clear_group_names_in(definition.entities, visited_defs)
      end

      count
    end

    def self.save_selection
      model = Sketchup.active_model
      selection = model.selection.to_a
      if selection.empty?
        UI.messagebox("Bạn chưa chọn gì cả. Hãy chọn các group hoặc đối tượng cần lưu.")
        return
      end

      selected_path = Sketchup.read_default("BlendUp", "DefaultPath", nil)
      unless selected_path
        UI.messagebox("Vui lòng thiết lập đường dẫn lưu trước.")
        set_save_path
        selected_path = Sketchup.read_default("BlendUp", "DefaultPath", nil)
        return unless selected_path
      end

      model.start_operation("Clear Group Names & Save", true)
      begin
        groups_cleared = clear_group_names!(model)
        new_group = model.entities.add_group(selection)
        definition = model.definitions.add("Selected Objects")
        definition.entities.add_instance(new_group.definition, new_group.transformation)

        definition.save_as(selected_path)
        UI.messagebox("Đã xoá tên #{groups_cleared} group và lưu vào:\n#{selected_path}")
      rescue => error
        UI.messagebox("Lỗi khi lưu tệp: #{error.message}")
      ensure
        model.commit_operation
      end
    end

  end
end