module BlendUp
module Tools
  module GhostEngine
    GHOST_IDENTITY_TRANSFORMATION = Geom::Transformation.new

    # Kiểm tra độ nặng (đếm số face/edge). Có cache theo definition nên các
    # component/group bị lặp lại nhiều lần (bulông, cửa, dàn giáo...) chỉ bị
    # đếm hình học 1 lần duy nhất thay vì đếm lại cho từng instance.
    def check_heavy(entities, limit)
      walk_ghost_tree(entities, limit, [0], {}, GHOST_IDENTITY_TRANSFORMATION, nil, false)
    end

    # Gom điểm start/end của nét ghost trong cây hình học. Có cache theo
    # definition với lý do tương tự check_heavy.
    def collect_ghost_geometry(entities, current_tr = GHOST_IDENTITY_TRANSFORMATION, lines = [])
      include_soft = !has_hard_edge?(entities, Float::INFINITY)
      walk_ghost_tree(entities, Float::INFINITY, [0], {}, current_tr, lines, include_soft)
      lines
    end

    # Duyệt cây hình học MỘT LẦN DUY NHẤT: vừa đếm độ nặng vừa gom điểm ghost,
    # dùng chung 1 cache definition. Dùng thay cho việc gọi check_heavy rồi
    # collect_ghost_geometry riêng (tránh duyệt cây 2 lần, đỡ khựng máy lúc
    # kích hoạt tool với model nặng).
    # Trả về [is_too_heavy, lines] — nếu quá nặng thì lines luôn rỗng.
    def analyze_ghost_geometry(entities, limit)
      include_soft = !has_hard_edge?(entities, limit)
      lines = []
      too_heavy = walk_ghost_tree(entities, limit, [0], {}, GHOST_IDENTITY_TRANSFORMATION, lines, include_soft)
      [too_heavy, too_heavy ? [] : lines]
    end

    private

    # Dò nhanh xem cây hình học có ÍT NHẤT 1 nét cứng hay không, dừng ngay khi
    # tìm thấy. Dùng để quyết định có cần fallback sang nét mềm/mượt hay không
    # (ví dụ: sphere/cylinder chỉ toàn nét mềm thì ghost sẽ trống trơn nếu cứ
    # loại bỏ nét mềm như bình thường). Nếu hình học quá nặng thì trả về true
    # (coi như "có nét cứng") để khỏi phải quét 2 lần trên model khổng lồ — lúc
    # đó nhánh @is_too_heavy ở walk_ghost_tree sẽ tự lo phần fallback (vẽ bbox).
    def has_hard_edge?(entities, limit, count_ref = [0])
      entities.each do |ent|
        return true if count_ref[0] > limit
        case ent
        when Sketchup::Edge
          count_ref[0] += 1
          return true unless ent.soft? || ent.smooth?
        when Sketchup::Face
          count_ref[0] += 1
        when Sketchup::Group, Sketchup::ComponentInstance
          return true if has_hard_edge?(ent.definition.entities, limit, count_ref)
        end
      end
      false
    end

    # entities:  Sketchup::Entities đang duyệt
    # limit:     ngưỡng số face/edge tối đa trước khi coi là "quá nặng"
    # count_ref: mảng 1 phần tử dùng làm biến đếm truyền theo tham chiếu
    # def_cache: hash cache theo definition {definition => {count:, lines:, too_heavy:}}
    # current_tr: transform tích lũy từ gốc selection đến entities hiện tại
    # lines:     mảng Point3d output, hoặc nil nếu không cần gom điểm (chỉ đếm)
    # include_soft: true thì lấy cả nét mềm/mượt (dùng cho geometry toàn cạnh cong)
    def walk_ghost_tree(entities, limit, count_ref, def_cache, current_tr, lines, include_soft)
      entities.each do |ent|
        return true if count_ref[0] > limit

        case ent
        when Sketchup::Edge
          count_ref[0] += 1
          next if lines.nil?
          # Mặc định chỉ giữ nét cứng. Nếu cả cây hoàn toàn không có nét cứng
          # nào (VD: sphere) thì include_soft sẽ được bật để vẫn có gì đó vẽ.
          next if !include_soft && (ent.soft? || ent.smooth?)

          lines << ent.start.position.transform(current_tr)
          lines << ent.end.position.transform(current_tr)
        when Sketchup::Face
          count_ref[0] += 1
        when Sketchup::Group, Sketchup::ComponentInstance
          definition = ent.definition
          cached = def_cache[definition]

          if cached.nil?
            local_lines = lines.nil? ? nil : []
            local_count = [0]
            local_too_heavy = walk_ghost_tree(definition.entities, limit, local_count, def_cache, GHOST_IDENTITY_TRANSFORMATION, local_lines, include_soft)
            cached = { count: local_count[0], lines: local_lines, too_heavy: local_too_heavy }
            def_cache[definition] = cached
          end

          count_ref[0] += cached[:count]
          return true if cached[:too_heavy] || count_ref[0] > limit

          if lines && cached[:lines]
            # Điểm cache là tọa độ CỤC BỘ (chưa nhân transform riêng của instance),
            # nên khi ráp vào world phải nhân đủ current_tr (transform của cha) *
            # ent.transformation (vị trí/xoay/scale riêng của chính instance này).
            instance_tr = current_tr * ent.transformation
            cached[:lines].each_slice(2) do |p1, p2|
              lines << p1.transform(instance_tr)
              lines << p2.transform(instance_tr)
            end
          end
        end
      end
      count_ref[0] > limit
    end
  end
end
end
