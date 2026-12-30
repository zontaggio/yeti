import AppKit

/// The sitter. All drawing coordinates are in a 240 pt, top-down square.
final class YetiView: NSView {
  enum Motion: CaseIterable { case hello, keep, wake, notFound }
  override var isFlipped: Bool { true }
  override var intrinsicContentSize: NSSize { NSSize(width: 220, height: 220) }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  private let stage = CALayer(), trunk = CALayer(), skull = CALayer(), face = CALayer()
  private let eyes = CALayer(), arm = CALayer(), hand = CALayer(), ice = CALayer(), foot = CALayer()
  private let glint = CALayer(), spark = CALayer(), ticks = CALayer()
  private(set) var dark = false
  /// The block of ice he keeps his hand on.
  var block: NSRect { NSRect(x: bounds.width * 0.46, y: bounds.height * 0.53, width: bounds.width * 0.41, height: bounds.height * 0.29) }

  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true
    layer?.addSublayer(stage)
    paint()
  }
  required init?(coder: NSCoder) { nil }
  override func layout() {
    super.layout()
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    let scale = min(bounds.width, bounds.height) / 256
    stage.position = CGPoint(x: bounds.midX, y: bounds.midY + 4 * scale)
    stage.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
    CATransaction.commit()
  }
  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    let next = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    if next != dark { dark = next; paint() }
  }

  // A small absolute path vocabulary shared by the drawings and the vector exports.
  private static func path(_ commands: String) -> CGPath {
    let path = CGMutablePath()
    var tokens = commands.split(separator: " ").makeIterator()
    func p() -> CGPoint { CGPoint(x: Double(tokens.next()!)!, y: Double(tokens.next()!)!) }
    while let op = tokens.next() {
      switch op {
      case "M": path.move(to: p())
      case "L": path.addLine(to: p())
      case "Q": let a = p(); path.addQuadCurve(to: p(), control: a)
      case "C": let a = p(), b = p(); path.addCurve(to: p(), control1: a, control2: b)
      default: path.closeSubpath()
      }
    }
    return path
  }

  private static func rgb(_ v: Int) -> CGColor {
    NSColor(srgbRed: CGFloat(v >> 16) / 255, green: CGFloat(v >> 8 & 255) / 255,
            blue: CGFloat(v & 255) / 255, alpha: 1).cgColor
  }
  private static let ink = 0x102C32, snow = 0xFFFCED, gold = 0xFFB52C, frost = 0xA0CFC8
  private static func draw(_ parent: CALayer, _ fill: Int?, _ d: String, _ width: CGFloat = 0) {
    let shape = CAShapeLayer()
    shape.path = path(d)
    shape.fillColor = fill.map(rgb)
    shape.lineWidth = width
    shape.lineJoin = .round
    shape.lineCap = .round
    if width > 0 { shape.strokeColor = rgb(ink) }
    parent.addSublayer(shape)
  }

  static func emblem() -> CALayer {
    let m = CALayer()
    m.bounds = CGRect(x: 0, y: 0, width: 64, height: 64)
    draw(m, gold, "M 39 22 Q 55 19 61 5 Q 66 25 52 31 Z", 3)
    draw(m, snow, "M 13 27 Q 24 6 44 6 L 41 10 Q 57 11 61 30 L 57 29 Q 64 54 40 58 L 44 61 L 24 58 L 25 60 Q 8 55 8 39 L 3 41 Z", 3.5)
    draw(m, gold, "M 18 29 Q 0 29 2 6 Q 8 16 25 16 Q 19 21 18 29 Z", 3)
    draw(m, ink, "M 19 35 C 17 23 30 20 42 20 Q 55 19 55 33 C 65 55 22 61 19 35 Z")
    draw(m, gold, "M 27 34 C 27 27 34 26 34 33 C 34 40 27 41 27 34 Z M 44 32 C 44 25 51 25 51 32 C 51 39 44 39 44 32 Z")
    draw(m, snow, "M 28 43 L 51 42 L 37 45 L 34 50 L 31 45 Z")
    return m
  }

  static let mark: NSImage = {
    let layers = emblem().sublayers!.compactMap { $0 as? CAShapeLayer }
    return NSImage(size: NSSize(width: 32, height: 32), flipped: true) { rect in
      guard let c = NSGraphicsContext.current?.cgContext else { return false }
      c.saveGState()
      defer { c.restoreGState() }
      c.translateBy(x: rect.minX, y: rect.minY)
      c.scaleBy(x: rect.width / 64, y: rect.height / 64)
      for part in layers { part.render(in: c) }
      return true
    }
  }()

  private func paint() {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    defer { CATransaction.commit() }
    stage.bounds = CGRect(x: 0, y: 0, width: 240, height: 240)
    stage.sublayers = nil
    func joint(_ node: CALayer, _ parent: CALayer, _ x: CGFloat, _ y: CGFloat) {
      node.sublayers = nil
      node.bounds = stage.bounds
      node.position = CGPoint(x: x, y: y)
      node.anchorPoint = CGPoint(x: x / 240, y: y / 240)
      parent.addSublayer(node)
    }
    let k = Self.ink, w = Self.snow, a = Self.gold, b = dark ? 0x79B5B2 : Self.frost
    let draw = Self.draw
    draw(stage, dark ? 0x080F18 : 0xC7DED9, "M 7 211 Q 23 203 139 204 Q 226 204 236 212 Q 238 220 93 219 Q 10 219 7 211 Z", 0)

    // Back, haunch and the far wrist
    joint(trunk, stage, 95, 201)
    draw(trunk, w, "M 24 149 L 13 154 Q 14 125 31 104 L 21 106 C 46 70 80 58 123 57 C 171 61 196 108 194 159 L 209 184 Q 195 211 117 210 L 76 211 Q 15 210 24 149 Z", 4.5)
    draw(trunk, b, "M 26 153 Q 30 167 59 157 L 125 91 L 173 96 L 186 173 L 132 206 L 64 207 Q 23 200 26 153 Z", 0)
    draw(trunk, k, "M 111 171 Q 116 153 148 153 L 181 196 L 135 207 L 90 208 Z", 0)
    draw(trunk, w, "M 170 95 Q 212 94 225 127 L 216 123 L 222 154 L 167 165", 4)
    // Horns and a cornice of windblown snow
    joint(skull, trunk, 128, 111)
    skull.position = CGPoint(x: 118, y: 99)
    skull.setAffineTransform(CGAffineTransform(rotationAngle: -0.055))
    draw(skull, a, "M 153 53 Q 182 51 206 27 C 217 53 199 70 170 72 Z", 4.5)
    draw(skull, w, "M 73 91 L 55 101 Q 62 81 84 64 Q 102 23 158 26 L 149 34 Q 179 31 194 59 L 183 55 Q 197 67 198 89 L 191 85 C 201 128 144 142 103 122 L 106 128 Q 68 122 73 91 Z", 4.5)
    draw(skull, b, "M 75 91 Q 83 100 100 99 L 94 92 Q 123 123 170 119 Q 151 135 99 119 L 102 125 Q 71 118 75 91 Z", 0)
    draw(skull, a, "M 91 71 C 60 74 37 49 46 22 Q 60 46 102 45 Q 103 52 91 71 Z", 4.5)
    draw(skull, k, "M 71 68 Q 68 52 80 44 Q 74 56 77 69 Z M 60 62 Q 57 51 66 42 L 64 64 Z", 0)
    draw(skull, w, "M 87 78 Q 87 54 113 43 L 107 54 Q 127 46 147 51", 3.5)
    joint(face, skull, 147, 93)
    face.position = CGPoint(x: 143, y: 92)
    draw(face, k, "M 106 79 Q 111 61 144 61 C 173 59 183 68 182 83 Q 193 92 185 106 C 174 124 132 126 116 111 Q 105 102 106 79 Z", 0)
    draw(face, 0x36605E, "M 131 98 C 131 88 143 85 161 85 Q 183 84 184 97 Q 183 102 167 103 Q 132 109 131 98 Z", 0)
    draw(face, k, "M 148 97 Q 144 87 153 91 L 155 96 Z M 165 95 L 167 89 Q 174 87 172 94 Z", 0)
    draw(face, w, "M 129 107 Q 150 104 171 107 L 146 109 L 141 116 L 137 109 Z", 0)
    joint(eyes, face, 151, 78)
    draw(eyes, a, "M 128 77 C 128 68 137 68 137 76 C 137 86 128 86 128 77 Z M 163 75 C 163 67 171 66 171 75 C 171 83 163 84 163 75 Z", 0)

    // The ice block
    joint(ice, stage, 171, 210)
    draw(ice, 0x64E2DF, "M 113 154 L 145 134 L 212 137 L 222 148 L 219 198 L 194 211 L 126 209 L 115 198 Z", 4.5)
    draw(ice, 0x1A999C, "M 195 154 L 219 147 L 217 196 L 194 208 Z", 0)
    draw(ice, 0xC0FFEF, "M 117 154 L 147 137 L 210 139 L 219 146 L 195 156 Z", 0)
    draw(ice, 0xC0FFEF, "M 129 206 L 159 156 L 172 156 L 143 206 Z M 150 206 L 179 157 L 183 157 L 155 206 Z", 0)
    draw(ice, w, "M 169 159 L 197 155 L 194 186 L 190 163 Z M 203 174 L 209 156 L 214 154 Z", 0)
    draw(ice, 0x1A999C, "M 114 155 L 169 156 Q 173 180 138 178 L 125 190 Z", 0)
    draw(ice, k, "M 199 138 C 200 125 215 124 222 134 Q 237 153 223 160 L 219 159 Q 210 163 207 150 L 205 143 Z", 1)
    draw(ice, b, "M 219 159 Q 219 150 215 143 Q 221 146 222 159 Z", 0)
    joint(glint, ice, 174, 189)
    draw(glint, w, "M 174 177 L 177 186 L 185 188 L 177 191 L 174 201 L 171 192 L 162 189 L 171 186 Z", 0)
    // Elbow, forearm and overhanging knuckles
    joint(arm, stage, 59, 129)
    draw(arm, w, "M 51 110 C 34 121 19 159 46 173 Q 65 186 114 163 L 109 170 Q 132 165 149 151 L 142 135 L 120 128 L 123 134 Q 96 122 69 130", 4.5)
    draw(arm, b, "M 35 148 Q 51 165 92 148 L 85 155 Q 118 143 140 133 L 146 150 L 117 165 L 121 158 Q 39 194 35 148 Z", 0)
    draw(arm, k, "M 69 130 Q 62 133 58 140 Q 71 132 84 129 Z", 0)
    joint(hand, arm, 140, 137)
    draw(hand, k, "M 136 133 C 154 124 179 126 185 139 Q 194 155 183 162 Q 178 165 172 163 Q 166 172 155 168 C 149 175 137 171 135 164 Q 131 151 136 133 Z", 3)
    draw(hand, b, "M 153 168 L 152 149 Q 157 154 156 168 Z M 171 165 L 169 146 Q 173 148 174 163 Z", 0)
    // One enormous foot foreshortened towards us
    joint(foot, stage, 89, 210)
    foot.setAffineTransform(CGAffineTransform(rotationAngle: -0.20).scaledBy(x: 0.89, y: 0.86))
    draw(foot, w, "M 54 199 C 47 169 72 149 100 157 Q 120 160 129 177 L 122 176 Q 144 213 118 217 L 78 211 Z", 4)
    draw(foot, b, "M 88 175 Q 99 197 128 193 Q 128 207 114 207 L 76 207 Z", 0)
    draw(foot, k, "M 45 192 C 36 177 38 166 49 165 C 46 155 54 151 62 154 C 62 141 76 139 82 148 C 88 132 107 138 106 153 Q 106 163 100 170 Q 115 205 102 211 Q 62 221 45 192 Z", 2)
    draw(foot, 0x427470, "M 59 179 C 61 167 87 162 90 173 Q 93 181 77 183 Q 58 191 59 179 Z M 77 199 Q 72 191 88 189 Q 98 189 95 199 Q 90 205 77 199 Z", 0)

    // A fleck of light travels into and out of the block.
    joint(spark, stage, 174, 189)
    draw(spark, a, "M 174 172 Q 176 185 187 189 Q 176 192 174 206 Q 172 192 161 189 Q 172 185 174 172 Z", 2.5)
    draw(spark, w, "M 174 181 L 177 189 L 174 196 L 171 189 Z", 0)
    spark.setAffineTransform(CGAffineTransform(scaleX: 0.00001, y: 0.00001))
    joint(ticks, stage, 192, 78)
    draw(ticks, a, "M 201 65 L 211 50 L 217 56 Z M 204 74 L 226 67 L 227 75 Z M 203 82 L 220 86 L 217 92 Z", 0)
    ticks.setAffineTransform(CGAffineTransform(scaleX: 0.00001, y: 0.00001))
  }

  /// All model layers stay at rest. Only the render server advances the keys.
  func play(_ m: Motion) {
    let nodes = [skull, face, eyes, trunk, arm, hand, foot, ice, glint, spark, ticks]
    let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    let id = "gesture"
    if reduce { nodes.forEach { $0.removeAnimation(forKey: id) }; return }

    typealias Key = (time: Double, pose: CGAffineTransform)
    func at(_ ms: Double, _ x: CGFloat = 0, _ y: CGFloat = 0, _ degrees: CGFloat = 0,
            _ sx: CGFloat = 1, _ sy: CGFloat = 1) -> Key {
      (ms, CGAffineTransform(translationX: x, y: y).rotated(by: degrees * .pi / 180).scaledBy(x: sx, y: sy))
    }
    var active = Set<ObjectIdentifier>()
    func track(_ node: CALayer, _ keys: Key...) {
      active.insert(ObjectIdentifier(node))
      let base = node.affineTransform()
      let start = node.animation(forKey: id) == nil ? base : node.presentation()?.affineTransform() ?? base
      let poses = keys.dropLast().map { key in
        node === spark || node === ticks ? key.pose : base.concatenating(key.pose)
      }
      let a = CAKeyframeAnimation(keyPath: "transform")
      a.values = ([start] + poses + [base]).map { NSValue(caTransform3D: CATransform3DMakeAffineTransform($0)) }
      let end = keys.last!.time
      a.keyTimes = [0] + keys.map { NSNumber(value: $0.time / end) }
      a.duration = end / 1000
      a.timingFunctions = Array(repeating: CAMediaTimingFunction(controlPoints: 1/3, 0.10, 2/3, 0.90), count: keys.count)
      node.add(a, forKey: id)
    }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    defer { CATransaction.commit() }
    switch m {
    case .hello:
      // Eyes first, then the quick chin-up greeting. The heel answers late.
      track(eyes, at(70, -3, 1, 0, 1, 0.09), at(170, -4, -2, 0, 1.1, 1.14), at(420, -3, -1), at(670))
      track(face, at(105, -3, 3), at(265, -8, -4, -2), at(455, -4, 1), at(770))
      track(skull, at(115, 1, 6, 4, 1.03, 0.96), at(295, -2, -5, -4), at(515, 1, 3, 2), at(680, 0, -1), at(850))
      track(trunk, at(135, 0, 1, 0, 1, 0.97), at(345, -1, 0, -1, 1, 1.015), at(690))
      track(hand, at(180), at(300, 0, -3, -8), at(470, 0, 1, 3), at(640))
      track(foot, at(235), at(380, 1, -2, 9), at(530, 0, 0, -3), at(735))
    case .keep:
      // Follow the incoming light and press the ice firmly into place.
      track(eyes, at(160, 3, -2), at(395, 3, 4), at(520, 1, 3, 0, 1, 0.08), at(630, 1, 2), at(860))
      track(skull, at(180, -2, -2, -2), at(495, 4, 4, 5, 1.02, 0.95), at(715, 0, -2, -1), at(965))
      track(face, at(165, 3, -3), at(410, 2, 3), at(640, 2, 4), at(835))
      track(arm, at(110, 0, 1, 2), at(285, 0, 0, -4), at(480, 0, 1, 5), at(650, 0, 0, -1), at(845))
      track(hand, at(160), at(365, 0, 0, -10), at(510, 0, 0, 6, 1.08, 0.91), at(745))
      track(ice, at(405), at(505, 0, 0, 0, 1.035, 0.87), at(690, 0, 0, 0, 0.99, 1.04), at(870))
      track(spark, at(65, 49, -127, -25, 0.01, 0.01), at(185, 45, -106, -15, 1.1, 1.1),
            at(310, 37, -39, 22, 0.84, 1.2), at(420, 0, 0, 0, 1.12, 0.87), at(595))
      track(glint, at(370), at(490, 0, 0, 0, 1.6, 1.6), at(765))
    case .wake:
      // The ice springs back under the palm. The eyes chase the escaping fleck.
      track(arm, at(190, 0, 1, 4), at(398, 0, -1, -6), at(635, 0, 0, 2), at(865))
      track(hand, at(205, 0, 0, 4), at(468, 0, -1, -9), at(730, 0, 0, 4), at(920))
      track(ice, at(180, 0, 0, 0, 1.035, 0.88), at(352, 1, -6, -2, 0.96, 1.08), at(565, 0, 0, 0, 1.03, 0.95), at(745))
      track(skull, at(185, 3, 6, 5, 1, 0.94), at(415, -6, -3, -4), at(635, -2, -3, -6), at(895, 1, 2, 2), at(1090))
      track(face, at(210, 4, 4), at(465, 2, 0), at(685, 1, -4), at(980))
      track(eyes, at(170, 3, 2, 0, 1, 0.12), at(320, 3, 1), at(630, 3, -3, 0, 1.1, 1.15), at(930))
      track(spark, at(140, 0, 0, 0, 0.01, 0.01), at(270, 6, -5, -7, 1.25, 1.25), at(432, 38, -51, 20, 0.82, 1.38),
            at(590, 46, -121, 33, 1.05, 1.05), at(745, 27, -164, 45, 0.01, 0.01), at(746))
      track(glint, at(195, 0, 0, 0, 1.4, 1.4), at(320, 0, 0, 0, 0.1, 0.1), at(645, 0, 0, 0, 0.1, 0.1), at(920))
    case .notFound:
      // A double take, looking past each side of the block.
      track(skull, at(95, 2, 3, 2), at(285, -11, 3, -6), at(420, -9, 4, -5),
            at(627, 8, 6, 7), at(805, 5, 5, 5), at(990, -1, -1, -1), at(1140))
      track(trunk, at(145), at(355, -2, 0, -2), at(700, 2, 0, 2), at(1030))
      track(face, at(200, -11, 1, -4), at(400, -12, 4), at(570, 2, 2, 2), at(825, 2, 2), at(1030))
      track(eyes, at(95, -4, 0, 0, 1, 0.08), at(175, -5, 0), at(410, -5, 1),
            at(530, 3, 0), at(805, 3, 1), at(880, 1, 1, 0, 1, 0.08), at(990))
      track(ticks, at(145, -14, 9, 15, 0.01, 0.01), at(255, -12, 4, -8, 1.15, 1.15),
            at(350, -9, 1, -4, 0.96, 0.96), at(485, -2, -7, 8, 0.01, 0.01), at(486))
      track(foot, at(385), at(605, -2, -2, -7), at(787, 0, 0, 3), at(995))
    }
    // Bring interrupted parts that have no track in the new gesture back home.
    for node in nodes where !active.contains(ObjectIdentifier(node)) && node.animation(forKey: id) != nil {
      track(node, at(105))
    }
  }
}
