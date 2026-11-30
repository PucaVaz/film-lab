# Velarium

Camera-first film simulation app (Swift, SwiftUI, Metal) for the PDI course. See README.md.

## Build and test (macOS, Xcode 27)

```sh
xcodegen                                    # regenerate Velarium.xcodeproj after adding/removing files
xcodebuild -project Velarium.xcodeproj -scheme Velarium -destination 'platform=macOS' build
cd Packages/VelariumCore && xcodebuild -scheme VelariumCore -destination 'platform=macOS' test
```

Metal kernels only compile through Xcode/xcodebuild; `swift build` is not enough.

## Rules
- All 17 course operations must stay reachable in Ferramentas with sliders, original next to result, and PNG save.
- UI text is Portuguese; Latin only for names and mottos (Volumen, Officina, film names).
- Every op runs on the original image, never on the previous result. Gray PNGs stay 8-bit gray.
- Each op needs a known-value test in `Packages/VelariumCore/Tests`.
- Don't use Core Image or MPS built-in filters for the course operations; the group must be able to explain the math.
