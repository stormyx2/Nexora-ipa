# patch_project.rb — wires the four new Swift files into the Nexora target,
# adds the encrypt-assets + remove-www build phases, and adds the
# NSMotionUsageDescription key to Info.plist. Idempotent — safe to re-run.
#
# Runs inside the GitHub Actions macOS job before `xcodebuild archive`, so a
# fresh clone always lands with the closed-source wiring applied, without
# anyone touching Xcode by hand.
#
# Requires: gem install xcodeproj  (preinstalled on github-hosted macos runners)
require "xcodeproj"

PROJECT_PATH = File.expand_path("../../NexoraPanel-xcode/NexoraPanel.xcodeproj", __dir__)
APP_GROUP    = "NexoraPanel"
TARGET_NAME  = "NexoraPanel"

NEW_SOURCE_FILES = %w[
  VaultKey.swift
  AssetVault.swift
  VXSchemeHandler.swift
  IntegrityGuard.swift
  SessionKey.swift
]

project = Xcodeproj::Project.open(PROJECT_PATH)
target  = project.targets.find { |t| t.name == TARGET_NAME } or abort "target #{TARGET_NAME} not found"
group   = project.main_group.find_subpath(APP_GROUP, false) or abort "group #{APP_GROUP} not found"

# 1) Add the new Swift source files to the group + the target's Sources phase.
NEW_SOURCE_FILES.each do |fn|
  next if group.files.any? { |f| f.path == fn }
  file_ref = group.new_reference(fn)
  target.add_file_references([file_ref])
  puts "  + source: #{fn}"
end

# 2) Append two Run Script Build Phases, in order.
#    (encrypt-assets.py writes the vault, then remove-www.sh wipes the raw copy.)
def add_run_script(target, name, script)
  phase = target.build_phases.find do |p|
    p.is_a?(Xcodeproj::Project::Object::PBXShellScriptBuildPhase) && p.name == name
  end
  if phase
    phase.shell_script = script
    puts "  ~ build phase updated: #{name}"
  else
    phase = target.new_shell_script_build_phase(name)
    phase.shell_path   = "/bin/bash"
    phase.shell_script = script
    puts "  + build phase added: #{name}"
  end
  phase
end

add_run_script(target, "VOID X — Copy build key into bundle", <<~SH)
  set -euo pipefail
  bash "${SRCROOT}/../tools/ci/copy_build_key.sh"
SH

add_run_script(target, "VOID X — Encrypt panel assets", <<~SH)
  set -euo pipefail
  if [ -z "${VOIDX_BUILD_KEY:-}" ]; then
    echo "error: VOIDX_BUILD_KEY env var not set" >&2; exit 1
  fi
  pip3 install --quiet --break-system-packages cryptography || pip3 install --quiet cryptography
  python3 "${SRCROOT}/../tools/encrypt-assets.py" \\
    --in  "${SRCROOT}/NexoraPanel/www" \\
    --out "${BUILT_PRODUCTS_DIR}/${UNLOCALIZED_RESOURCES_FOLDER_PATH}/assets.vault" \\
    --key "${VOIDX_BUILD_KEY}"
SH

add_run_script(target, "VOID X — Strip raw www/ from .app", <<~SH)
  set -euo pipefail
  bash "${SRCROOT}/../tools/remove-www.sh"
SH

# 3) Make sure the Info.plist carries NSMotionUsageDescription so iOS grants
#    DeviceOrientationEvent to the WKWebView without a permission prompt.
plist_path = File.expand_path("../../NexoraPanel-xcode/NexoraPanel/Info.plist", __dir__)
plist_src  = File.read(plist_path)
unless plist_src.include?("NSMotionUsageDescription")
  motion = <<~PL
    \t<key>NSMotionUsageDescription</key>
    \t<string>Used by the Compass view to detect your heading direction.</string>
  PL
  new_src = plist_src.sub(/<\/dict>\s*<\/plist>\s*\z/, "#{motion}</dict>\n</plist>\n")
  File.write(plist_path, new_src)
  puts "  + Info.plist: NSMotionUsageDescription added"
end

project.save
puts "[+] project patched: #{PROJECT_PATH}"
