PLUGIN_PATH = File.expand_path("~/Library/Application Support/SketchUp 2026/SketchUp/Plugins/BlendUp")

$LOADED_FEATURES.delete_if { |f| f.include?("BlendUp") }
load File.join(PLUGIN_PATH, "main.rb")
puts "[BlendUp] Reloaded at #{Time.now.strftime('%H:%M:%S')}"
