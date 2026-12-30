import AppKit

let dir = CommandLine.arguments[1]
let _ = NSApplication.shared
let view = YetiView(frame: NSRect(x: 0, y: 0, width: 240, height: 240))
view.layout()
func rgb(_ v: Int) -> CGColor {
  CGColor(srgbRed: CGFloat(v >> 16) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
}
func png(_ name: String, _ w: Int, _ h: Int, _ body: (CGContext) -> Void) {
  let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  c.translateBy(x: 0, y: CGFloat(h))
  c.scaleBy(x: 1, y: -1)
  body(c)
  let rep = NSBitmapImageRep(cgImage: c.makeImage()!)
  try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
}
func theme(_ dark: Bool) {
  view.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
  view.viewDidChangeEffectiveAppearance()
}
func render(_ c: CGContext, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat) {
  c.saveGState()
  c.translateBy(x: x, y: y)
  c.scaleBy(x: size/240, y: size/240)
  view.layer!.render(in: c)
  c.restoreGState()
}
func visit(_ l: CALayer, _ f: (CALayer) -> Void) {
  f(l)
  for part in l.sublayers ?? [] { visit(part, f) }
}
// CALayer.render(in:) takes the model tree. Seek the installed CA tracks offline,
// evaluating the same cubic timing curve (x1=1/3, x2=2/3), then restore the model.
struct Track {
  let node: CALayer, times: [Double], values: [CGAffineTransform], duration: Double
  init?(_ node: CALayer) {
    guard let a = node.animation(forKey: "gesture") as? CAKeyframeAnimation else { return nil }
    precondition(a.isRemovedOnCompletion && a.repeatCount == 0 && a.duration < 1.2)
    self.node = node
    times = a.keyTimes!.map(\.doubleValue)
    values = a.values!.map { CATransform3DGetAffineTransform(($0 as! NSValue).caTransform3DValue) }
    duration = a.duration
    node.removeAnimation(forKey: "gesture")
  }
  func seek(_ time: Double) {
    let p = time / duration
    guard let i = times.firstIndex(where: { $0 > p }) else { node.setAffineTransform(values.last!); return }
    let t = (p - times[i-1]) / (times[i] - times[i-1])
    let u = t*t*t + 2.7*t*t*(1-t) + 0.3*t*(1-t)*(1-t)
    let a = values[i-1], b = values[i]
    func lerp(_ x: CGFloat, _ y: CGFloat) -> CGFloat { x+(y-x)*u }
    let rotation = lerp(atan2(a.b,a.a), atan2(b.b,b.a))
    let sx = lerp(hypot(a.a,a.b), hypot(b.a,b.b)), sy = lerp(hypot(a.c,a.d), hypot(b.c,b.d))
    node.setAffineTransform(CGAffineTransform(translationX: lerp(a.tx,b.tx), y: lerp(a.ty,b.ty)).rotated(by: rotation).scaledBy(x: sx, y: sy))
  }
}
CATransaction.begin()
CATransaction.setDisableActions(true)
theme(false)
for motion in YetiView.Motion.allCases {
  view.play(motion)
  var tracks: [Track] = []
  visit(view.layer!) { if let t = Track($0) { tracks.append(t) } }
  guard let duration = tracks.map(\.duration).max() else { fatalError("Turn off Reduce Motion to export") }
  let name = String(describing: motion)
  func seek(_ time: Double) { tracks.forEach { $0.seek(time) } }
  png(name, 4*285, 3*285) { c in
    c.setFillColor(rgb(0xF5F9FF)); c.fill(CGRect(x:0,y:0,width:1140,height:855))
    for i in 0..<12 {
      seek(duration * Double(i) / 11)
      render(c, CGFloat(i%4)*285, CGFloat(i/4)*285, 285)
    }
  }
  if CommandLine.arguments.contains("--movies") {
    for i in 0...Int(ceil(duration*60)) {
      seek(Double(i)/60)
      png(String(format: "\(name)-%03d", i), 640, 640) { c in
        c.setFillColor(rgb(0xF5F9FF)); c.fill(CGRect(x:0,y:0,width:640,height:640))
        render(c, 0, 0, 640)
      }
    }
  }
  seek(2)
  // Interrupt the motion before commit, without a screen or display clock.
  view.play(motion)
  view.play(.hello)
  visit(view.layer!) { node in
    precondition((node.animationKeys() ?? []).filter { $0 == "gesture" }.count <= 1)
    if let t = Track(node) { t.seek(2) }
  }
}
CATransaction.commit()

// Write the vector sources directly from the same model paths.
func n(_ x: CGFloat) -> String {
  x.rounded() == x ? String(Int(x)) : String(format: "%.5f", x)
}
func d(_ path: CGPath) -> String {
  var commands = [String]()
  path.applyWithBlock { element in
    let e = element.pointee
    func p(_ i: Int) -> String { "\(n(e.points[i].x)) \(n(e.points[i].y))" }
    switch e.type {
    case .moveToPoint: commands.append("M\(p(0))")
    case .addLineToPoint: commands.append("L\(p(0))")
    case .addQuadCurveToPoint: commands.append("Q\(p(0)) \(p(1))")
    case .addCurveToPoint: commands.append("C\(p(0)) \(p(1)) \(p(2))")
    default: commands.append("Z")
    }
  }
  return commands.joined()
}
func hex(_ color: CGColor?) -> String {
  guard let color, let c = color.components else { return "none" }
  return "#" + c.prefix(3).map { String(format:"%02X",Int(($0*255).rounded())) }.joined()
}
func vectors(_ node: CALayer, root: Bool = true) -> String {
  if let s = node as? CAShapeLayer, let p = s.path {
    let outline = s.lineWidth > 0 ? " stroke=\"\(hex(s.strokeColor))\" stroke-width=\"\(n(s.lineWidth))\"" : ""
    return "<path fill=\"\(hex(s.fillColor))\"\(outline) d=\"\(d(p))\"/>\n"
  }
  let a = node.affineTransform()
  if a.a < 0.001 { return "" }
  let body = (node.sublayers ?? []).map { vectors($0, root: false) }.joined()
  if root { return body }
  let x = node.bounds.width * node.anchorPoint.x, y = node.bounds.height * node.anchorPoint.y
  let matrix = [a.a,a.b,a.c,a.d,node.position.x-x*a.a-y*a.c,node.position.y-x*a.b-y*a.d]
  if matrix == [1,0,0,1,0,0] { return body }
  return "<g transform=\"matrix(\(matrix.map(n).joined(separator:" ")))\">\n\(body)</g>\n"
}
func export(_ name: String, _ side: Int, _ body: String) {
  let svg = """
  <svg xmlns="http://www.w3.org/2000/svg" width="\(side)" height="\(side)" viewBox="0 0 \(side) \(side)" stroke-linecap="round" stroke-linejoin="round">
  \(body)</svg>
  """
  try! svg.write(toFile: "\(dir)/\(name).svg", atomically:true, encoding:.utf8)
}
export("mark", 64, vectors(YetiView.emblem()))
theme(true)
export("hero-dark", 240, vectors(view.layer!))
theme(false)
export("hero", 240, vectors(view.layer!))
let stage = view.layer!.sublayers![0]
let head = stage.sublayers![1].sublayers!.last!
let tile = "M512 100H636C725 100 774 100 825 127C855 143 881 169 897 199C924 250 924 299 924 388V636C924 725 924 774 897 825C881 855 855 881 825 897C774 924 725 924 636 924H388C299 924 250 924 199 897C169 881 143 855 127 825C100 774 100 725 100 636V388C100 299 100 250 127 199C143 169 169 143 199 127C250 100 299 100 388 100Z"
let icon = """
<defs>
<linearGradient id="pool" x1="0" y1="0" x2="0" y2="1">
<stop stop-color="#C2FFE3"/><stop offset=".48" stop-color="#63E1D7"/><stop offset="1" stop-color="#119A9E"/>
</linearGradient>
<linearGradient id="edge" x1="0" y1="0" x2="0" y2="1">
<stop stop-color="#FFFFFF" stop-opacity=".75"/><stop offset=".55" stop-color="#C2FFE3" stop-opacity=".2"/><stop offset="1" stop-color="#0D626B" stop-opacity=".75"/>
</linearGradient>
<clipPath id="mask"><path d="\(tile)"/></clipPath>
</defs>
<path fill="url(#pool)" d="\(tile)"/>
<g clip-path="url(#mask)">
<path fill="#FFFFFF" opacity=".18" d="M35 545L374 75H505L51 734Z M63 757L545 75H587L80 799Z"/>
<path fill="#056678" opacity=".14" d="M458 950L911 356L968 384L558 957Z M615 963L934 508V970Z"/>
<path d="\(tile)" fill="none" stroke="url(#edge)" stroke-width="15"/>
</g>
<g transform="translate(526 511) rotate(-6) scale(4.12) translate(-126 -76)">
<path fill="#0C5459" opacity=".44" transform="translate(0 7)" d="M76 70Q39 56 46 22Q60 46 102 45Q118 22 158 26L149 34Q168 33 179 44L206 27Q218 50 192 70L198 89L191 85C201 128 144 142 103 122L106 128Q68 122 73 91L55 101Z"/>
\(vectors(head))</g>
"""
export("icon-mac", 1024, icon)
let appIcon = NSImage(contentsOfFile: dir + "/icon-mac.svg")!
func drawImage(_ img: NSImage, _ c: CGContext, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat) {
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
  img.draw(in: CGRect(x:x,y:y,width:size,height:size), from: .zero, operation:.sourceOver, fraction:1, respectFlipped:true, hints:nil)
  NSGraphicsContext.restoreGraphicsState()
}
func label(_ t: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ c: CGContext, _ dark: Bool) {
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
  (t as NSString).draw(at: NSPoint(x:x,y:y), withAttributes:[.font:NSFont.systemFont(ofSize:size,weight:.medium),.foregroundColor:NSColor(cgColor:rgb(dark ? 0xC8D6EE : 0x445776))!])
  NSGraphicsContext.restoreGraphicsState()
}
png("contact", 1200, 720) { c in
  for dark in [false,true] {
    let y: CGFloat = dark ? 360 : 0
    theme(dark)
    c.setFillColor(rgb(dark ? 0x0F1524 : 0xF5F9FF))
    c.fill(CGRect(x:0,y:y,width:1200,height:360))
    c.setFillColor(rgb(dark ? 0x141C2E : 0xE1EBF8))
    c.fill(CGRect(x:0,y:y,width:290,height:360))
    label("On ice",32,y+30,17,c,dark)
    label("New tab",340,y+30,17,c,dark)
    label("macOS",676,y+30,17,c,dark)
    for (i,s) in [CGFloat(16),24,32].enumerated() {
      let x = CGFloat(36+82*i)
      drawImage(YetiView.mark,c,x+16-s/2,y+108-s/2,s)
      label("\(Int(s)) px",x,y+142,12,c,dark)
    }
    drawImage(YetiView.mark,c,32,y+214,32)
    label("2 on ice",72,y+222,12,c,dark)
    label("›",246,y+216,20,c,dark)
    render(c, 343, y+72, 220)
    label("220 pt",435,y+306,12,c,dark)
    for (i,s) in [CGFloat(16),32,64,128,256].enumerated() {
      let x = CGFloat([667,722,786,902,1080][i])
      drawImage(appIcon,c,x-s/2,y+180-s/2,s)
      label("\(Int(s))",x-8,y+306,12,c,dark)
    }
  }
}
png("silhouette",760,300) { c in
  c.setFillColor(rgb(0xF5F9FF)); c.fill(CGRect(x:0,y:0,width:760,height:300))
  let mark = YetiView.emblem()
  for node in [mark, stage] {
    visit(node) { layer in
      if let s = layer as? CAShapeLayer {
        if s.fillColor != nil { s.fillColor = rgb(0) }
        if s.strokeColor != nil { s.strokeColor = rgb(0) }
      }
    }
  }
  for (i,s) in [CGFloat(16),24,32,200].enumerated() {
    c.saveGState()
    c.translateBy(x: CGFloat([28,92,160,230][i]), y:150-s/2)
    c.scaleBy(x:s/64,y:s/64)
    mark.render(in:c)
    c.restoreGState()
  }
  stage.sublayers!.first!.isHidden = true
  render(c,468,10,280)
}
png("icon-sizes", 1632, 2048) { c in
  for dark in [false,true] {
    let y: CGFloat = dark ? 1024 : 0
    c.setFillColor(rgb(dark ? 0x0F1524 : 0xF5F9FF))
    c.fill(CGRect(x:0,y:y,width:1632,height:1024))
    drawImage(appIcon,c,0,y,1024)
    drawImage(appIcon,c,1024,y+32,512)
    drawImage(appIcon,c,1024,y+592,256)
    drawImage(appIcon,c,1312,y+592,128)
    for (j,s) in [CGFloat(16),32,64].enumerated() {
      drawImage(appIcon,c,[1320,1376,1440][j],y+830-s/2,s)
    }
  }
}

// CoreSVG dithers its gradient. Use one solid span per device row for the
// full-resolution icon so runs of equal pixels compress in the ICNS.
let rows = (0..<824).map { i -> String in
  let t = Double(i) / 823
  let (a,b,u) = t < 0.48 ? ([194,255,227],[99,225,215],t/0.48) : ([99,225,215],[17,154,158],(t-0.48)/0.52)
  let color = zip(a,b).map { x,y in String(format:"%02X",Int((Double(x)*(1-u)+Double(y)*u).rounded())) }.joined()
  return ##"<rect x="100" y="\##(100+i)" width="824" height="1" fill="#\##(color)"/>"##
}.joined()
let clip = "<g clip-path=\"url(#mask)\">"
let svg = try! String(contentsOfFile: dir + "/icon-mac.svg", encoding: .utf8)
let raster = svg.replacingOccurrences(of: "url(#pool)", with: "#63E1D7").replacingOccurrences(of: clip, with: clip + rows)
try! raster.write(toFile: dir + "/tile.svg", atomically:true, encoding:.utf8)
