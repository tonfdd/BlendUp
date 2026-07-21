module BlendUp
module Tools
  class SnapLocator
    attr_reader :current_normal

    def initialize(selection, original_transforms)
      @selection = selection
      @original_transforms = original_transforms
      @input_point = Sketchup::InputPoint.new
      @current_normal = nil
      @cached_original_corners = []

      restore_original_transforms!

      @selection.each do |ent|
        # FIX: DÙNG LOCAL BOUNDING BOX ĐỂ LẤY CHÍNH XÁC CÁC GÓC DÙ VẬT THỂ XOAY NGHIÊNG
        if ent.respond_to?(:definition)
          local_bb = ent.definition.bounds
          tr = ent.transformation
          8.times { |i| @cached_original_corners << local_bb.corner(i).transform(tr) }
        elsif ent.respond_to?(:bounds)
          bb = ent.bounds
          8.times { |i| @cached_original_corners << bb.corner(i) }
        end
      end
    end

    def reset!
      @input_point.clear
      @current_normal = nil
    end

    def snapped?
      @input_point.valid?
    end

 # TÌM VÀ SỬA HÀM pick THÀNH THẾ NÀY:
    def pick(view, x, y, enabled:, is_ghost_mode: false)
      return nil unless enabled

      # FIX CRASH: Nếu Ghost Mode đang bật, vật thể thật đã ẩn (hidden).
      # Không cần (và không được) gọi restore_original_transforms! liên tục.
      # Việc thay đổi Transform quá nhanh trong lúc bắt điểm sẽ làm văng SketchUp Windows.
      restore_original_transforms! unless is_ghost_mode

      @input_point.pick(view, x, y)

      target = @input_point.valid? ? @input_point.position : nil

      if @input_point.valid? && @input_point.face
        local_normal = @input_point.face.normal
        @current_normal = local_normal.transform(@input_point.transformation).normalize
      else
        @current_normal = nil
      end

      target
    end

    def restore_original_transforms!
      @selection.each do |ent|
        ent.transformation = @original_transforms[ent] if @original_transforms.key?(ent)
      end
    end

    def find_closest_corner(target_pt, fallback_pt)
      return fallback_pt if @selection.empty? || target_pt.nil?

      closest_pt = fallback_pt
      min_dist = Float::INFINITY

      @cached_original_corners.each do |corner|
        dist = corner.distance(target_pt)
        if dist < min_dist
          min_dist = dist
          closest_pt = corner
        end
      end

      closest_pt
    end

    def draw_default(view)
      @input_point.draw(view) if @input_point.valid?
    end

    # GROUND AUTO-SNAP: raycast 4 góc đáy của bbox (tại vị trí preview thô, tức
    # bbox gốc + transform truyền vào) thẳng xuống -Z để tìm khoảng cách "rơi"
    # tới nền bên dưới. Trả về offset Z (Float âm = hạ xuống) hoặc nil nếu
    # không góc nào raytest trúng gì.
    def ground_snap_offset(entities, transform)
      model = Sketchup.active_model

      # Dựng bbox tổng ở vị trí GỐC (trước khi grab) từ local bounds + transform
      # gốc của từng entity, để chính xác dù vật xoay nghiêng (giống cách dựng
      # @cached_original_corners ở initialize).
      bb = Geom::BoundingBox.new
      any_valid = false
      entities.each do |ent|
        next unless ent.valid?
        any_valid = true
        orig_tr = @original_transforms[ent] || ent.transformation
        if ent.respond_to?(:definition)
          local_bb = ent.definition.bounds
          8.times { |i| bb.add(local_bb.corner(i).transform(orig_tr)) }
        elsif ent.respond_to?(:bounds)
          8.times { |i| bb.add(ent.bounds.corner(i)) }
        end
      end
      return nil unless any_valid

      # Corner 0..3 của BoundingBox luôn là 4 góc ĐÁY (z = min).
      bottom_corners = (0..3).map { |i| bb.corner(i).transform(transform) }

      # Ẩn tạm các entity đang grab để raytest không tự đâm vào chính vật đang
      # kéo. Phải lưu lại trạng thái hidden gốc vì có entity có thể đã hidden
      # sẵn từ trước khi user grab (restore không được set nhầm thành hiện ra).
      original_hidden = {}
      begin
        entities.each do |ent|
          next unless ent.valid?
          original_hidden[ent] = ent.hidden?
          ent.hidden = true
        end

        min_gap = nil
        bottom_corners.each do |corner|
          hit = model.raytest(corner, Geom::Vector3d.new(0, 0, -1))
          next unless hit

          gap = corner.z - hit[0].z
          min_gap = gap if min_gap.nil? || gap < min_gap
        end

        min_gap.nil? ? nil : -min_gap
      ensure
        original_hidden.each { |ent, was_hidden| ent.hidden = was_hidden if ent.valid? }
      end
    end

    def tooltip
      @input_point.valid? ? @input_point.tooltip : nil
    end
  end
end
end