# Running Velarium without Xcode (macOS)

For a Mac with only the Command Line Tools (`swift` works, `xcodebuild` and `metal` don't).
The normal path is still Xcode, see README.md.

How it works: SwiftPM can't compile `.metal` files without Xcode, so this builds a copy of the
project in `.build/no-xcode` (ignored by git) where:

1. The shaders are shipped as source and `GPU.swift` compiles each one at launch with
   `device.makeLibrary(source:)` (the GPU driver has its own Metal compiler).
2. The files in `App/` are symlinked into a SwiftPM executable and built with `swift build`.
3. The binary is wrapped in `Velarium.app` with an Info.plist (needed for camera access) and signed ad hoc.

The repo itself is not changed. `App/` is symlinked, so after editing app code just rerun the script;
after editing `Packages/VelariumCore`, rerun it too (the package is copied).

## Build and open

Run from the repo root:

```sh
set -e
R=$PWD; S=$R/.build/no-xcode
rm -rf "$S"; mkdir -p "$S/Sources/VelariumApp"
cp -R "$R/Packages/VelariumCore" "$S/VelariumCore"; rm -rf "$S/VelariumCore/.build"

# Ship the .metal files as plain resources
sed -i '' 's/resources: \[.process("Shaders")\]/resources: [.copy("Shaders")]/' "$S/VelariumCore/Package.swift"

# Compile the shaders at runtime, one library per .metal file
python3 - "$S/VelariumCore/Sources/VelariumCore/GPU.swift" <<'EOF'
import sys
p = sys.argv[1]; s = open(p).read()
s = s.replace("    let library: MTLLibrary\n", "    let libraries: [MTLLibrary]\n")
s = s.replace("        self.library = try device.makeDefaultLibrary(bundle: .module)\n",
"""        let dir = Bundle.module.url(forResource: "Shaders", withExtension: nil)!
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "metal" }
        self.libraries = try files.map { try device.makeLibrary(source: String(contentsOf: $0, encoding: .utf8), options: nil) }
""")
s = s.replace("guard let function = library.makeFunction(name: name)",
              "guard let function = libraries.lazy.compactMap({ $0.makeFunction(name: name) }).first")
open(p, "w").write(s)
EOF

# Executable target with the app sources
for f in "$R"/App/*.swift; do ln -s "$f" "$S/Sources/VelariumApp/"; done
cat > "$S/Package.swift" <<'EOF'
// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "VelariumRunner",
    platforms: [.macOS(.v15)],
    dependencies: [.package(path: "VelariumCore")],
    targets: [.executableTarget(name: "VelariumApp", dependencies: ["VelariumCore"])],
    swiftLanguageModes: [.v5]
)
EOF
(cd "$S" && swift build)

# Wrap in an .app bundle
A=$S/Velarium.app
mkdir -p "$A/Contents/MacOS" "$A/Contents/Resources"
cp "$S/.build/debug/VelariumApp" "$A/Contents/MacOS/Velarium"
cp -R "$S/.build/debug/VelariumCore_VelariumCore.bundle" "$A/Contents/Resources/"
cat > "$A/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.velarium.app.dev</string>
<key>CFBundleName</key><string>Velarium</string>
<key>CFBundleExecutable</key><string>Velarium</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>NSPrincipalClass</key><string>NSApplication</string>
<key>NSCameraUsageDescription</key><string>O Velarium usa a câmera para fotografar com um filme aplicado.</string>
</dict></plist>
EOF
codesign --force --deep -s - "$A"
"$A/Contents/MacOS/Velarium" &
```

To open it again later without rebuilding: `.build/no-xcode/Velarium.app/Contents/MacOS/Velarium &`

## Notes

- The app finds its shaders through the build folder path baked into `Bundle.module`, so keep
  `.build/no-xcode` where it is (don't move the `.app` elsewhere).
- If a shader has a syntax error, `GPU.shared` is nil and nothing renders; Xcode would have shown the
  error at build time. Run `.build/no-xcode/Velarium.app/Contents/MacOS/Velarium` from the terminal to see logs.
- Start the binary from the terminal, not with `open` or a double click. Launched from the terminal,
  the camera permission comes from the terminal app (which already has it). Every rebuild changes the
  ad hoc signature, so a `.app` opened on its own has no camera grant and the preview stays black
  with no prompt.
- Tests (`VelariumCoreTests`) still need Xcode: they use the unmodified package.
