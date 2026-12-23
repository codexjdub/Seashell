import SeashellCore

/// What each coat is colored, a touch darker in dark mode, where a dark cat
/// is outlined lighter so it shows. Friday the 13th's black cat wears the
/// black one.
struct CatPalette {
    let fur: UInt32
    let line: UInt32
    /// Nil for a plain coat.
    var stripe: UInt32?
    /// Paws, and round the mouth.
    let sock: UInt32
    let muzzle: UInt32
    let whisker: UInt32
    var eye: UInt32 = 0x2A2A30
    /// Bright eyes with slit pupils, in place of plain ones.
    var iris: UInt32?
    /// Eyes closed, happy or asleep.
    var closedEye: UInt32 = 0x2A2A30
    var mouth: UInt32 = 0x2A2A30
    var earInside: UInt32 = 0xF2B3BD
    /// A calico's two.
    var patches: (orange: UInt32, brown: UInt32)?

    static func of(_ coat: CatCoat, dark: Bool) -> CatPalette {
        switch coat {
        case .grayTabby:
            dark ? CatPalette(fur: 0x9C9EA6, line: 0x5A5C63, stripe: 0x7C7E86, sock: 0xE6E6EA, muzzle: 0xE6E6EA, whisker: 0x5A5C63)
                : CatPalette(fur: 0xA3A5AD, line: 0x6C6E76, stripe: 0x84868E, sock: 0xF4F4F6, muzzle: 0xF4F4F6, whisker: 0x6C6E76)
        case .ginger:
            dark ? CatPalette(fur: 0xE3A05C, line: 0x85501F, stripe: 0xC97E36, sock: 0xF3E9DC, muzzle: 0xF3E9DC, whisker: 0x85501F)
                : CatPalette(fur: 0xF0AC66, line: 0xA6642A, stripe: 0xD98A3E, sock: 0xFFF6EA, muzzle: 0xFFF6EA, whisker: 0xA6642A)
        case .calico:
            dark ? CatPalette(fur: 0xEDE9DF, line: 0x746C5E, sock: 0xF4F1EA, muzzle: 0xF4F1EA, whisker: 0x746C5E, patches: (0xDB9047, 0x544E49))
                : CatPalette(fur: 0xFBF8F1, line: 0x958C7C, sock: 0xFFFFFF, muzzle: 0xFFFFFF, whisker: 0x958C7C, patches: (0xE79A4B, 0x5B554F))
        case .tuxedo:
            CatPalette(fur: dark ? 0x4A4B52 : 0x46474E, line: dark ? 0x85868D : 0x1C1D21, sock: dark ? 0xECECF0 : 0xFBFBFB,
                       muzzle: dark ? 0xECECF0 : 0xFBFBFB, whisker: 0x8A8B92, iris: 0x9CCB6B, closedEye: 0xC4C5CB, earInside: 0x9C6E7A)
        case .black:
            CatPalette(fur: 0x3B3C42, line: dark ? 0x74757C : 0x1C1D21, stripe: 0x4C4D54, sock: 0x3B3C42, muzzle: 0x46474E,
                       whisker: 0x8A8B92, iris: 0xE5CF3F, closedEye: 0xA4A5AC, mouth: 0xA4A5AC, earInside: 0x9C6E7A)
        case .white:
            dark ? CatPalette(fur: 0xEEEDE9, line: 0x7C7971, sock: 0xF6F5F2, muzzle: 0xF6F5F2, whisker: 0x7C7971, eye: 0x3D6FA8)
                : CatPalette(fur: 0xFCFBF8, line: 0xA9A59B, sock: 0xFFFFFF, muzzle: 0xFFFFFF, whisker: 0xA9A59B, eye: 0x3D6FA8)
        }
    }
}
