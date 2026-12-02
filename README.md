# Velarium

*Toda cena sob um véu de cor.*

Velarium is a camera-first film simulation app for Mac and iPhone, built on the 17 operations of
the PDI course (Introdução ao PDI, UFPB). The name is the dyed awning stretched over the Colosseum,
which tinted the light on everyone below: a colour filter over a whole scene.

Swift + SwiftUI for the app, hand-written Metal kernels for the image operations,
Accelerate (vDSP) for the FFT filters, ImageIO for PNG.

## What the app does

- **Câmera** opens with Ambra 400 already on. iPhone looks like the iOS 7 Camera: tap the film
  name or the three circles for a live 3×3 grid of every film, swipe the viewfinder or tap the
  strip above the shutter to change film. Mac looks like Photo Booth: big preview, red shutter,
  **Efeitos** opens the grid, the filmstrip of shots runs along the bottom.
- **Volumen** is the gallery. Each shot keeps its untouched original; the film is just settings.
  **Importar PNG** adds a file with "Sem filme".
- **Officina** is the editor. Tab **Filme**: change the film and fine-tune its five stages
  (Tom, Cor, Halação, Suavidade, Grão), then Salvar PNG. Tab **Ferramentas**: the 17 operations
  on the original, side by side with the result, processing time in ms, Salvar PNG.
- **Ferramentas** also opens on its own (Mac: button in the bar or ⇧⌘T; iPhone: the sliders icon
  at the top of the camera) with Abrir PNG, which is the quickest path for the live grading.

## The operations (Ferramentas)

| Família | Operação | Parâmetros |
|---|---|---|
| Tom | Limiarização | T |
| Tom | Transformação logarítmica | c |
| Tom | Transformação de potência (gama) | γ, c |
| Tom | Equalização de histograma | (mostra histogramas antes e depois) |
| Tom | Fatiamento de intensidade | A, B, fora da faixa preto/manter |
| Cor | Separar canais RGB | canal no resultado (mostra os três canais; só imagens coloridas) |
| Cor | Separar canais HSV | canal no resultado (mostra os três canais; só imagens coloridas) |
| Suavização e realce | Filtro gaussiano | σ, janela |
| Suavização e realce | Mediana, mínimo, máximo | janela |
| Suavização e realce | Máscara de nitidez | k, σ, janela |
| Suavização e realce | Laplaciano | c, janela (mostra o realce e o laplaciano ajustado) |
| Suavização e realce | Sobel | mostrar magnitude/Gx/Gy, janela |
| Frequência | Gaussiano na frequência | passa-baixa/alta, D0 |
| Frequência | Butterworth | passa-baixa/alta, D0, ordem n |
| Ruído e restauração | Ruído gaussiano | μ, σ, semente |
| Ruído e restauração | Ruído sal e pimenta | Ps, Pp, semente |
| Ruído e restauração | Mediana adaptativa | Smax |

Every operation always runs on the original, never on the previous result.
Gray PNGs stay 8-bit gray from load to save.

## Code map

- `Packages/VelariumCore` — the image processing engine, shared by Mac and iPhone.
  - `PDIImage.swift` PNG load/save through ImageIO.
  - `GPU.swift` runs Metal kernels (convention: inputs, then output, params at buffer 0).
  - `ImageOperation.swift` the protocol every op follows and the list Ferramentas shows.
  - `Ops/` one file per family, each op documented with its formula.
  - `Shaders/` the Metal kernels: `Pointwise`, `Spatial`, `Noise`, `Film`.
  - `Film.swift` the film stocks and the renderer that chains tone, colour, halation, softness, grain.
  - `Tests/` known-value tests for the ops, the gray PNG round trip and every film stock.
- `App/` the SwiftUI app: camera (`CameraController`, `CameraPreview`, `CameraScreen` for iPhone,
  `PhotoBoothView` for Mac), `Volumen`, `OfficinaView`, `ToolsView`.

## Build and run (Xcode 27, macOS 15 or later)

```sh
brew install xcodegen
xcodegen                    # creates Velarium.xcodeproj from project.yml
open Velarium.xcodeproj
```

Pick the **Velarium** scheme and **My Mac**, then Run. For an iPhone, choose your team under
Signing & Capabilities first. Run the engine tests with Cmd+U on the **VelariumCore** scheme.

Metal shaders in the package only compile through Xcode (or `xcodebuild`), so plain `swift build`
builds but fails at runtime with "kernel not found".
