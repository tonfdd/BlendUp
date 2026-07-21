require_relative "grab_tool"
require_relative "../geometry/screen_math"

module BlendUp
module Tools
  @operation_in_progress = false
  class << self
    attr_accessor :operation_in_progress
  end

  def self.activate_duplicate_tool
    return if BlendUp::Tools.operation_in_progress

    model = Sketchup.active_model
    original_selection = model.selection.to_a

    if original_selection.empty?
      UI.messagebox("Hãy chọn đối tượng trước khi Duplicate.")
      return
    end

    supported, unsupported = original_selection.partition do |ent|
      ent.is_a?(Sketchup::Group) || ent.is_a?(Sketchup::ComponentInstance)
    end

    if supported.empty?
      UI.messagebox(
        "Duplicate hiện chỉ hỗ trợ Group và Component. " \
        "Hãy gom hình học rời (face/edge) thành Group rồi thử lại."
      )
      return
    end

    model.start_operation("Duplicate", true, true)
    new_entities = duplicate_selection(model, supported)

    if new_entities.empty?
      model.abort_operation
      UI.messagebox("Không nhân bản được đối tượng đã chọn.")
      return
    end

    unless unsupported.empty?
      UI.messagebox(
        "Đã bỏ qua #{unsupported.size} đối tượng không phải Group/Component " \
        "(chưa hỗ trợ nhân bản trực tiếp)."
      )
    end

    model.selection.clear
    model.selection.add(new_entities)
    model.commit_operation

    # GỌI GRABTOOL VỚI ALLOW_ARRAY = TRUE
    model.select_tool(
      GrabTool.new(
        merge_with_previous: true,
        restore_selection_on_cancel: original_selection,
        initial_jump: true,
        allow_array: true 
      )
    )
  end

  def self.duplicate_selection(model, entities)
    target_entities = model.active_entities

    entities.map do |ent|
      new_inst = target_entities.add_instance(ent.definition, ent.transformation)
      new_inst.layer = ent.layer
      new_inst.material = ent.material
      new_inst.hidden = ent.hidden?
      new_inst.name = ent.name if ent.is_a?(Sketchup::ComponentInstance) && !ent.name.empty?
      new_inst
    end
  end

  unless file_loaded?(__FILE__)
    file_loaded(__FILE__)
  end
end
end