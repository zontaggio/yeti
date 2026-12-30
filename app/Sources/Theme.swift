import CoreGraphics

/// A theme is one place, by day and by night. The first one is the default.
struct Theme {
  struct Palette { let frameTop, frameBottom, page, raised, selected, ink, soft, accent: Int; let grain: CGFloat }
  let id, name: String, light, dark: Palette

  static let all = [
    Theme(id: "mono", name: "Mono",
      light: Palette(frameTop: 0xECEDEF, frameBottom: 0xECEDEF, page: 0xFAFAFB, raised: 0xFFFFFF, selected: 0xFFFFFF, ink: 0x15181C, soft: 0x5B636D, accent: 0x0B7F86, grain: 0),
      dark: Palette(frameTop: 0x131518, frameBottom: 0x131518, page: 0x0C0E10, raised: 0x1C1F23, selected: 0x282C31, ink: 0xF0F2F4, soft: 0x969EA8, accent: 0x5CE1E6, grain: 0)),
    Theme(id: "ice", name: "Ice",
      light: Palette(frameTop: 0xE2EEF8, frameBottom: 0xCDE7E9, page: 0xF5FAFD, raised: 0xFCFEFF, selected: 0xFFFFFF, ink: 0x14293A, soft: 0x48606F, accent: 0x0F7F83, grain: 0.02),
      dark: Palette(frameTop: 0x15202F, frameBottom: 0x0C2A31, page: 0x0E1722, raised: 0x1A2A3A, selected: 0x27405A, ink: 0xEAF5FA, soft: 0x9DB6C6, accent: 0x64E2DF, grain: 0.03)),
    Theme(id: "aurora", name: "Aurora",
      light: Palette(frameTop: 0xE6DCFB, frameBottom: 0xC5F1DD, page: 0xFAF8FF, raised: 0xFFFFFF, selected: 0xFFFFFF, ink: 0x23183F, soft: 0x554B70, accent: 0x6A3BD1, grain: 0.02),
      dark: Palette(frameTop: 0x1D1440, frameBottom: 0x073A35, page: 0x100D24, raised: 0x241B45, selected: 0x3A2C68, ink: 0xF1EDFF, soft: 0xB4AAD6, accent: 0x7FF0BC, grain: 0.03)),
    Theme(id: "ember", name: "Ember",
      light: Palette(frameTop: 0xFFE3CC, frameBottom: 0xF7BFA6, page: 0xFFF8F2, raised: 0xFFFFFF, selected: 0xFFFDFB, ink: 0x3B170C, soft: 0x73402D, accent: 0xB8390F, grain: 0.03),
      dark: Palette(frameTop: 0x2A1210, frameBottom: 0x4A1B0B, page: 0x1B0D0B, raised: 0x331B15, selected: 0x5A2C1A, ink: 0xFFEFE4, soft: 0xDDB09B, accent: 0xFF9A4D, grain: 0.04)),
    Theme(id: "forest", name: "Forest",
      light: Palette(frameTop: 0xEFF1D9, frameBottom: 0xC6DDB4, page: 0xFBFCF3, raised: 0xFFFFFF, selected: 0xFDFFF7, ink: 0x1C2B14, soft: 0x48593C, accent: 0x37751A, grain: 0.03),
      dark: Palette(frameTop: 0x18210F, frameBottom: 0x0B2B1E, page: 0x0D150D, raised: 0x1D2A19, selected: 0x31482A, ink: 0xF0F7E6, soft: 0xADC29E, accent: 0xBDE872, grain: 0.04)),
    Theme(id: "comic", name: "Comic",
      light: Palette(frameTop: 0xFFE45C, frameBottom: 0xFFC83D, page: 0xFFFBEA, raised: 0xFFFFFF, selected: 0xFFFFFF, ink: 0x1B1238, soft: 0x4C3A2A, accent: 0xD0204A, grain: 0.05),
      dark: Palette(frameTop: 0x241A66, frameBottom: 0x3C1470, page: 0x120E33, raised: 0x2A2070, selected: 0x4A2FA0, ink: 0xFFFBEA, soft: 0xC9BEF2, accent: 0xFFD83D, grain: 0.05)),
    Theme(id: "bubblegum", name: "Bubblegum",
      light: Palette(frameTop: 0xFFD3E8, frameBottom: 0xFFDFC9, page: 0xFFF7FB, raised: 0xFFFFFF, selected: 0xFFFFFF, ink: 0x43102C, soft: 0x7A3A5B, accent: 0xC4146C, grain: 0.02),
      dark: Palette(frameTop: 0x3A0F2E, frameBottom: 0x4A1A22, page: 0x1F0A19, raised: 0x42183A, selected: 0x6B2455, ink: 0xFFEDF6, soft: 0xE4AECB, accent: 0xFF85BE, grain: 0.03)),
    Theme(id: "newsprint", name: "Newsprint",
      light: Palette(frameTop: 0xEDE6D6, frameBottom: 0xE2D8C2, page: 0xF8F4EA, raised: 0xFFFDF7, selected: 0xFBF8F0, ink: 0x25211B, soft: 0x575044, accent: 0xA82A14, grain: 0.08),
      dark: Palette(frameTop: 0x23211D, frameBottom: 0x1A1815, page: 0x151310, raised: 0x2D2A25, selected: 0x413C34, ink: 0xF4EFE3, soft: 0xB9B09D, accent: 0xF2805F, grain: 0.07)),
    Theme(id: "terminal", name: "Terminal",
      light: Palette(frameTop: 0xE6EBE4, frameBottom: 0xE6EBE4, page: 0xF7FAF5, raised: 0xFFFFFF, selected: 0xFDFFFB, ink: 0x10190F, soft: 0x4C5B49, accent: 0x157A2C, grain: 0),
      dark: Palette(frameTop: 0x0B100C, frameBottom: 0x0B100C, page: 0x060906, raised: 0x121A13, selected: 0x1C2A1E, ink: 0xD6F5D9, soft: 0x7FA386, accent: 0x4AF07A, grain: 0)),
    Theme(id: "pitch", name: "Pitch",
      light: Palette(frameTop: 0xF2F2F2, frameBottom: 0xF2F2F2, page: 0xFFFFFF, raised: 0xFFFFFF, selected: 0xFFFFFF, ink: 0x000000, soft: 0x585858, accent: 0x000000, grain: 0),
      dark: Palette(frameTop: 0x000000, frameBottom: 0x000000, page: 0x000000, raised: 0x161616, selected: 0x262626, ink: 0xFFFFFF, soft: 0xA6A6A6, accent: 0xFFFFFF, grain: 0)),
  ]

  /// A square of even noise. It repeats without a seam because no dot depends on its neighbour.
  static func grainTile() -> CGImage {
    let n = 128; var x: UInt32 = 0x9E3779B9
    var px = [UInt8](); px.reserveCapacity(n * n)
    for _ in 0..<n * n { x ^= x << 13; x ^= x >> 17; x ^= x << 5; px.append(UInt8(truncatingIfNeeded: x >> 11)) }
    return CGContext(data: &px, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!.makeImage()!
  }
}
