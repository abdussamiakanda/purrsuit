import CoreGraphics
import Foundation

struct RGB {
    let r, g, b: Double
    init(_ hex: UInt32) {
        r = Double((hex >> 16) & 255) / 255
        g = Double((hex >> 8) & 255) / 255
        b = Double(hex & 255) / 255
    }
    var linear: Vec { Vec(pow(r, 2.2), pow(g, 2.2), pow(b, 2.2)) }
}

/// Raw values are the pattern numbers in CatShader.swift.
enum Pattern: Int { case solid, tabby, tuxedo, calico, tortie, points }

/// To add a coat, add an entry to `Coat.all`; the menu picks it up.
struct Coat {
    let id: String
    let name: String
    let pattern: Pattern
    let base: RGB
    let mark: RGB       // stripes, patches or points
    let light: RGB      // muzzle, chest, belly and paws
    let eye: RGB
    let nose: RGB
    var dark = RGB(0x2A2422)    // a calico's black patches

    static let all: [Coat] = [
        Coat(id: "orange", name: "Orange Tabby", pattern: .tabby, base: RGB(0xEBAF74), mark: RGB(0xCB7C3E),
             light: RGB(0xFDF0DE), eye: RGB(0x9FB552), nose: RGB(0xD98C80)),
        Coat(id: "brown", name: "Brown Tabby", pattern: .tabby, base: RGB(0xAF9475), mark: RGB(0x54402F),
             light: RGB(0xDCCBB2), eye: RGB(0xA9B24A), nose: RGB(0xB56B60)),
        Coat(id: "silver", name: "Silver Tabby", pattern: .tabby, base: RGB(0xB4B7BA), mark: RGB(0x46494E),
             light: RGB(0xF0F0F0), eye: RGB(0x86B562), nose: RGB(0xC98078)),
        Coat(id: "black", name: "Black", pattern: .solid, base: RGB(0x2C2A2C), mark: RGB(0x2C2A2C),
             light: RGB(0x2C2A2C), eye: RGB(0xD9A829), nose: RGB(0x2A2426)),
        Coat(id: "white", name: "White", pattern: .solid, base: RGB(0xF1EEE9), mark: RGB(0xF1EEE9),
             light: RGB(0xF7F5F2), eye: RGB(0x6AA6CF), nose: RGB(0xE6A09A)),
        Coat(id: "tuxedo", name: "Tuxedo", pattern: .tuxedo, base: RGB(0x2A292B), mark: RGB(0x2A292B),
             light: RGB(0xF3F1EE), eye: RGB(0xB4B845), nose: RGB(0xC98A84)),
        Coat(id: "grey", name: "Blue-Grey", pattern: .solid, base: RGB(0x7F8790), mark: RGB(0x7F8790),
             light: RGB(0x8B939B), eye: RGB(0xCC8F2C), nose: RGB(0x555A62)),
        Coat(id: "calico", name: "Calico", pattern: .calico, base: RGB(0xF3EEE7), mark: RGB(0xCF8142),
             light: RGB(0xF7F4F0), eye: RGB(0xB0A840), nose: RGB(0xE39C94)),
        Coat(id: "tortie", name: "Tortoiseshell", pattern: .tortie, base: RGB(0x2F2826), mark: RGB(0x9A6238),
             light: RGB(0x2F2826), eye: RGB(0xCFA030), nose: RGB(0x5B4340)),
        Coat(id: "siamese", name: "Siamese", pattern: .points, base: RGB(0xE6D8C3), mark: RGB(0x45332A),
             light: RGB(0xEEE4D4), eye: RGB(0x4B93D6), nose: RGB(0x3A2A24)),
        Coat(id: "cream", name: "Cream", pattern: .solid, base: RGB(0xE2CDAF), mark: RGB(0xE2CDAF),
             light: RGB(0xF7EBD8), eye: RGB(0xC58A2F), nose: RGB(0xDC938A)),
    ]

    static func named(_ id: String?) -> Coat { all.first { $0.id == id } ?? all[0] }
}
