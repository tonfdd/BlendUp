## Dev workflow: reload nhanh BlendUp trong SketchUp (không cần khởi động lại)

### Bối cảnh
`require_relative` trong Ruby chỉ load file 1 lần. Sau khi sửa code trong bất kỳ file con nào (VD: Tools/grab_tool.rb), cần một lệnh reload thủ công để SketchUp thấy thay đổi mà không cần tắt/mở lại app.

### Đường dẫn xác nhận trên máy này
- Plugins folder: ~/Library/Application Support/SketchUp 2026/SketchUp/Plugins/
- Repo code: /Users/doductoan/Library/CloudStorage/OneDrive-Personal/Sketchup Setup/Rbz file/02_Development/BlendUp/Claude test cowork/

QUAN TRỌNG: Hiện tại BlendUp/ và BlendUp.rb trong Plugins là BẢN COPY THỦ CÔNG, chưa phải symlink trỏ về repo. Xem mục "Symlink" bên dưới để chuyển sang symlink — khi đó sửa code trong repo sẽ có hiệu lực ngay trong SketchUp mà không cần copy tay.

### Symlink (đề xuất, cần tự chạy trong Terminal)
Claude không có quyền gõ lệnh trong Terminal (bị chặn vì lý do an toàn), nên anh tự chạy các lệnh sau:

    cd ~/Library/Application\ Support/SketchUp\ 2026/SketchUp/Plugins/

    # Backup bản copy hiện tại (đề phòng)
    mv BlendUp BlendUp_manual_backup
    mv BlendUp.rb BlendUp_manual_backup.rb

    # Tạo symlink trỏ về repo
    ln -s "/Users/doductoan/Library/CloudStorage/OneDrive-Personal/Sketchup Setup/Rbz file/02_Development/BlendUp/Claude test cowork/BlendUp" BlendUp
    ln -s "/Users/doductoan/Library/CloudStorage/OneDrive-Personal/Sketchup Setup/Rbz file/02_Development/BlendUp/Claude test cowork/BlendUp.rb" BlendUp.rb

Kiểm tra lại bằng lệnh `ls -la` — nếu thấy BlendUp và BlendUp.rb có mũi tên "->" trỏ về repo là đã đúng. Sau bước này, xoá backup nếu mọi thứ chạy ổn.

### Quy trình reload hàng ngày (Ruby Console+ đã cài sẵn)
Máy này ĐÃ cài Ruby Console+ (ae_Console by Aerilius, bản 3.1.7) — nó thay thế luôn menu mặc định nên trong menu chỉ thấy tên "Ruby Console" (Extensions → Developer → Ruby Console), không có mục "Ruby Console+" riêng, nhưng thực chất chính là Console+. Đã xác nhận phím ↑ gọi lại lệnh cũ hoạt động bình thường trong console này.

1. Mở SketchUp → Extensions → Developer → Ruby Console.
2. Lần đầu tiên: mở file dev_reload.rb (nằm ở gốc repo, ngoài BlendUp/), copy toàn bộ nội dung, dán vào Ruby Console, nhấn Enter để chạy.
3. Các lần sau khi sửa code: nhấn phím mũi tên lên (↑) trong ô nhập của Ruby Console để gọi lại lệnh reload vừa chạy, Enter để chạy lại — không cần dán lại từ đầu.
4. Thấy dòng "[BlendUp] Reloaded at HH:MM:SS" xuất hiện là reload thành công.

### Giới hạn cần nhớ
- Phần tạo toolbar/menu trong main.rb nằm trong khối `unless file_loaded?(__FILE__) ... end` — khối này CHỈ chạy 1 lần khi SketchUp khởi động, không chạy lại khi reload (để tránh tạo trùng toolbar/icon).
- Nếu đang sửa/thêm mới UI::Command, icon, hoặc bất kỳ thứ gì nằm trong khối file_loaded? đó → phải tắt/mở lại SketchUp để thấy thay đổi, snippet reload không áp dụng cho phần này.
- Snippet reload chỉ phù hợp cho: sửa logic bên trong các class Tool (grab_tool, rotate_tool, duplicate_tool, add_primitive_tool...), snap_locator, axis_lock_controller, shared_tool_menu, ghost_engine, screen_math, send_blender.
- Khi reload sẽ thấy các warning kiểu "already initialized constant..." trong console — đây là bình thường (do các hằng số bị định nghĩa lại), không phải lỗi, có thể bỏ qua.

### Đã kiểm tra thực tế trên máy này (17/7/2026)
- Mở Extensions → Developer → Ruby Console, dán snippet dev_reload.rb, chạy thành công — nhận đúng "[BlendUp] Reloaded at 14:59:57".
- Console log lúc khởi động có dòng "ae_Console_3.1.7 AutoInstall Finished" — xác nhận đây chính là Ruby Console+, dù menu hiển thị tên "Ruby Console".
- Đã test phím ↑ trong ô nhập lệnh: gọi lại đúng dòng lệnh puts vừa chạy trước đó — tính năng gọi lại lệnh cũ hoạt động bình thường.
- Test được thực hiện trên bản BlendUp/ hiện có trong Plugins (bản copy thủ công, chưa symlink) — cơ chế reload hoạt động đúng độc lập với việc có symlink hay không; symlink chỉ giúp không phải copy tay code mới vào Plugins mỗi lần sửa.
