import SwiftUI

/// Velarium colours, from the brand sheet. Named after Lucretius' dyed awnings.
enum Palette {
    static let lutea = Color(red: 0xF2 / 255, green: 0xB6 / 255, blue: 0x32 / 255)      // accent
    static let russa = Color(red: 0xB5 / 255, green: 0x44 / 255, blue: 0x2E / 255)      // shutter red
    static let ferrugina = Color(red: 0x3D / 255, green: 0x35 / 255, blue: 0x52 / 255)
    static let travertine = Color(red: 0xEC / 255, green: 0xE3 / 255, blue: 0xD2 / 255)
    static let nero = Color(red: 0x0D / 255, green: 0x0B / 255, blue: 0x09 / 255)
    static let bronze = Color(red: 0x9A / 255, green: 0x7A / 255, blue: 0x4C / 255)
}

extension Font {
    /// Small caps label in the iOS 7 camera style ("AMBRA 400").
    static let cameraLabel = Font.system(size: 13, weight: .semibold).width(.expanded)
}
