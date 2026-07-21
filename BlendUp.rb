require 'sketchup.rb'
require 'extensions.rb'
module BlendUp
  module Tools
    extension = SketchupExtension.new(
    "BlendUp",
    "BlendUp/main"
    )
    extension.description =
    "Basic tool blender for Sketchup"
    extension.version = "1.0.0"
    extension.creator = "Tonf"

    Sketchup.register_extension(extension, true)
  end
end