# Velarium

Velarium is a camera-first film simulation app for Mac and iPhone, built on the 17 operations of the PDI course.
Swift + SwiftUI for the app, hand-written Metal kernels for the image operations.

## What is here today

- `Packages/VelariumCore`: the image processing core, shared by both apps.
  - `PDIImage.swift` loads and saves PNG with ImageIO. Gray PNGs stay one-channel 8-bit end to end.
  - `GPU.swift` runs one Metal kernel over an image.
  - `Operation.swift` is the protocol every course op follows, plus the list the Tools tab shows.
  - `Ops/` has Threshold and Gamma. `Shaders/Pointwise.metal` has their kernels.
  - `Tests/` checks the gray round trip and known values for both ops.
- `App/`: a first Tools screen. Open a PNG, pick an op, move the sliders, see original and result
  side by side with the processing time, save the result as PNG.

The camera, the film grid and the Film tab come next. See `BUILD_PLAN.md`.

## Open it in Xcode (Xcode 27, macOS 15 or later)

Option A, with XcodeGen (one command):

```sh
brew install xcodegen
xcodegen          # creates Velarium.xcodeproj from project.yml
open Velarium.xcodeproj
```

Option B, by hand:

1. Xcode > File > New > Project > Multiplatform > App. Name it Velarium, save it in this folder.
2. Delete the generated `ContentView.swift` and `VelariumApp.swift`, then drag the `App` folder in.
3. File > Add Package Dependencies > Add Local, pick `Packages/VelariumCore`, add it to the Velarium target.
4. In Signing & Capabilities > App Sandbox, set User Selected File to Read/Write.

Run the "My Mac" destination. Run the core tests with Cmd+U on the VelariumCore scheme.
Metal shaders in the package only compile through Xcode, so `swift build` on the command line
will build but fail at runtime with "kernel not found". Use Xcode.
