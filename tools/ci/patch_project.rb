require "xcodeproj"
PROJECT_PATH = File.expand_path("../../NexoraPanel-xcode/NexoraPanel.xcodeproj", __dir__)
TARGET_NAME  = "NexoraPanel"
project = Xcodeproj::Project.open(PROJECT_PATH)
target  = project.targets.find { |t| t.name == TARGET_NAME } or abort "target not found"
# Strip any run-script build phases we added earlier — nothing to patch now
target.build_phases.reject! do |p|
  p.is_a?(Xcodeproj::Project::Object::PBXShellScriptBuildPhase) &&
    (p.name || "").start_with?("VOID X —")
end
# Make sure Info.plist has NSMotionUsageDescription (harmless if unused)
plist_path = File.expand_path("../../NexoraPanel-xcode/NexoraPanel/Info.plist", __dir__)
pl = File.read(plist_path)
unless pl.include?("NSMotionUsageDescription")
  pl = pl.sub(/<\/dict>\s*<\/plist>\s*\z/, "\t<key>NSMotionUsageDescription</key>\n\t<string>Used by the Compass view.</string>\n</dict>\n</plist>\n")
  File.write(plist_path, pl)
end
project.save
puts "[+] project cleaned"
