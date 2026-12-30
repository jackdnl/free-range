// Draws the printed and handwritten paper props of Free Range as PNG images.
import AppKit
func canvas(_ w: Int, _ h: Int, _ name: String, _ draw: (CGContext, CGFloat, CGFloat) -> Void) {
  let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
  let g = NSGraphicsContext(bitmapImageRep: rep)!; NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = g
  draw(g.cgContext, CGFloat(w), CGFloat(h)); NSGraphicsContext.restoreGraphicsState()
  try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1] + "/" + name))
}
func rgb(_ r: Int, _ g: Int, _ b: Int, _ a: CGFloat = 1) -> NSColor { NSColor(deviceRed: CGFloat(r)/255, green: CGFloat(g)/255, blue: CGFloat(b)/255, alpha: a) }
func text(_ s: String, _ font: String, _ size: CGFloat, _ x: CGFloat, _ y: CGFloat, _ c: NSColor, track: CGFloat = 0, centre: Bool = true, turn: CGFloat = 0, squeeze: CGFloat = 1) {
  let f = NSFont(name: font, size: size) ?? { print("missing font", font); return NSFont.systemFont(ofSize: size) }()
  let a = NSAttributedString(string: s, attributes: [.font: f, .foregroundColor: c, .kern: track])
  let b = a.size(); let g = NSGraphicsContext.current!.cgContext; g.saveGState(); g.translateBy(x: x, y: y); g.rotate(by: turn * .pi / 180); g.scaleBy(x: squeeze, y: 1)
  a.draw(at: NSPoint(x: centre ? -(b.width - track) / 2 : 0, y: -b.height / 2)); g.restoreGState()
}
func arcText(_ s: String, _ font: String, _ size: CGFloat, _ cx: CGFloat, _ cy: CGFloat, _ r: CGFloat, _ c: NSColor, track: CGFloat, top: Bool) {
  let f = NSFont(name: font, size: size)!; var widths: [CGFloat] = []; var total: CGFloat = 0
  for ch in s { let w = NSAttributedString(string: String(ch), attributes: [.font: f]).size().width + track; widths.append(w); total += w }
  var at = -total / 2; let g = NSGraphicsContext.current!.cgContext
  for (k, ch) in s.enumerated() { let mid = (at + widths[k] / 2) / r; at += widths[k]; g.saveGState(); g.translateBy(x: cx, y: cy)
    if top { g.rotate(by: -mid); g.translateBy(x: 0, y: r) } else { g.rotate(by: mid); g.translateBy(x: 0, y: -r) }
    let a = NSAttributedString(string: String(ch), attributes: [.font: f, .foregroundColor: c]); let b = a.size(); a.draw(at: NSPoint(x: -b.width / 2, y: -b.height / 2)); g.restoreGState() }
}
func wheat(_ g: CGContext, _ x: CGFloat, _ y: CGFloat, _ s: CGFloat, _ lean: CGFloat, _ c: NSColor) {
  g.saveGState(); g.translateBy(x: x, y: y); g.rotate(by: lean); g.scaleBy(x: s, y: s); c.setFill(); c.setStroke()
  g.setLineWidth(3.2); g.setLineCap(.round); g.move(to: CGPoint(x: 0, y: -150)); g.addCurve(to: CGPoint(x: 0, y: 108), control1: CGPoint(x: -8, y: -60), control2: CGPoint(x: 5, y: 20)); g.strokePath()
  for k in 0..<8 { let h = CGFloat(k) * 17 - 28; for side in [-1.0, 1.0] as [CGFloat] { g.saveGState(); g.translateBy(x: side * 2, y: h); g.rotate(by: -side * 0.52); let p = CGMutablePath(); p.move(to: .zero); p.addQuadCurve(to: CGPoint(x: 0, y: 38), control: CGPoint(x: side * 17, y: 17)); p.addQuadCurve(to: .zero, control: CGPoint(x: -side * 5, y: 17)); g.addPath(p); g.fillPath(); g.setLineWidth(1.3); g.move(to: CGPoint(x: 0, y: 36)); g.addLine(to: CGPoint(x: side * 5, y: 74)); g.strokePath(); g.restoreGState() } }
  g.saveGState(); g.translateBy(x: 0, y: 108); let q = CGMutablePath(); q.move(to: .zero); q.addQuadCurve(to: CGPoint(x: 0, y: 40), control: CGPoint(x: 11, y: 18)); q.addQuadCurve(to: .zero, control: CGPoint(x: -11, y: 18)); g.addPath(q); g.fillPath(); g.restoreGState(); g.restoreGState()
}
let red = rgb(170, 40, 28), blue = rgb(28, 52, 88), cream = rgb(243, 234, 214)
// Front of the flour bag. White is bare paper: the film multiplies this over a paper scan.
canvas(1400, 2000, "flour.png") { g, w, h in
  rgb(255, 255, 255).setFill(); g.fill(CGRect(x: 0, y: 0, width: w, height: h))
  blue.setFill(); g.fill(CGRect(x: 0, y: 0, width: w, height: 150)); g.fill(CGRect(x: 0, y: h - 130, width: w, height: 130))
  red.setFill(); g.fill(CGRect(x: 0, y: 162, width: w, height: 20)); g.fill(CGRect(x: 0, y: h - 162, width: w, height: 20))
  let c = CGPoint(x: w / 2, y: h * 0.545); let R: CGFloat = 520
  g.setLineWidth(12); red.setStroke(); g.strokeEllipse(in: CGRect(x: c.x - R, y: c.y - R, width: 2 * R, height: 2 * R)); g.setLineWidth(4); g.strokeEllipse(in: CGRect(x: c.x - R + 24, y: c.y - R + 24, width: 2 * R - 48, height: 2 * R - 48))
  g.strokeEllipse(in: CGRect(x: c.x - 352, y: c.y - 352, width: 704, height: 704))
  for k in 0..<72 { let a = CGFloat(k) * .pi / 36; g.setLineWidth(k % 2 == 0 ? 9 : 4); rgb(170, 40, 28, 0.30).setStroke(); g.move(to: CGPoint(x: c.x + cos(a) * 190, y: c.y + sin(a) * 190)); g.addLine(to: CGPoint(x: c.x + cos(a) * 344, y: c.y + sin(a) * 344)); g.strokePath() }
  arcText("SUNRISE  MILL", "Copperplate-Bold", 112, c.x, c.y, 432, blue, track: 16, top: true)
  arcText("STONE GROUND", "Copperplate-Bold", 70, c.x, c.y, 434, blue, track: 6, top: false)
  for k in -3...3 { let t = CGFloat(k); wheat(g, c.x + t * 34, c.y + 128 - abs(t) * 12, 1.28 - abs(t) * 0.06, -t * 0.20, rgb(196, 134, 32)) }
  rgb(255, 255, 255).setFill(); g.fill(CGRect(x: 90, y: c.y - 250, width: w - 180, height: 268)); red.setFill(); g.fill(CGRect(x: 90, y: c.y - 250, width: w - 180, height: 14)); g.fill(CGRect(x: 90, y: c.y + 4, width: w - 180, height: 14))
  text("FLOUR", "Rockwell-Bold", 300, c.x, c.y - 112, red, track: 22, squeeze: 1.02)
  text("Plain white, for bread, cakes", "Baskerville-SemiBoldItalic", 82, w / 2, 372, blue); text("and Sunday pancakes", "Baskerville-SemiBoldItalic", 82, w / 2, 288, blue)
  text("NET  WT.  1  KG", "Copperplate-Bold", 66, w / 2, 78, cream, track: 10); text("EST. 1887", "Copperplate-Bold", 60, w / 2, h - 66, cream, track: 14)
}
// The recipe card.
canvas(1500, 1000, "card.png") { g, w, h in
  rgb(248, 241, 224).setFill(); g.fill(CGRect(x: 0, y: 0, width: w, height: h)); g.setLineWidth(3)
  rgb(196, 82, 72, 0.85).setStroke(); g.move(to: CGPoint(x: 0, y: h - 205)); g.addLine(to: CGPoint(x: w, y: h - 205)); g.strokePath()
  rgb(110, 150, 185, 0.55).setStroke(); for k in 1..<8 { let y = h - 205 - CGFloat(k) * 104; g.move(to: CGPoint(x: 0, y: y)); g.addLine(to: CGPoint(x: w, y: y)); g.strokePath() }
  let ink = rgb(28, 38, 84); text("Sunday Pancakes", "BradleyHandITCTT-Bold", 132, 90, h - 118, ink, centre: false, turn: 0.6)
  let f = "BradleyHandITCTT-Bold"; for (k, s) in ["flour, a good heap", "4 eggs", "milk, half a jug", "pinch of salt", "butter!!  gas on high"].enumerated() { text(s, f, 100, 120, h - 262 - CGFloat(k) * 104, ink, centre: false, turn: [0.4, -0.3, 0.5, 0.1, 0.7][k]) }
  g.setLineCap(.round); g.setLineWidth(11); rgb(182, 36, 30).setStroke(); for k in 0..<3 { let x = 610 + CGFloat(k) * 58; g.move(to: CGPoint(x: x + 6, y: h - 322)); g.addCurve(to: CGPoint(x: x - 8, y: h - 408), control1: CGPoint(x: x + 2, y: h - 350), control2: CGPoint(x: x + 3, y: h - 380)); g.strokePath() }
}
// The lid of the egg box.
canvas(1600, 1100, "box.png") { g, w, h in
  rgb(255, 255, 255).setFill(); g.fill(CGRect(x: 0, y: 0, width: w, height: h)); let green = rgb(38, 78, 52)
  g.setLineWidth(10); green.setStroke(); g.strokeEllipse(in: CGRect(x: 250, y: 150, width: 1100, height: 800)); g.setLineWidth(4); g.strokeEllipse(in: CGRect(x: 276, y: 176, width: 1048, height: 748))
  text("Hen & Sons", "SnellRoundhand-Black", 172, w / 2, h / 2 + 90, green); text("SIX  FRESH  EGGS", "Copperplate-Bold", 76, w / 2, h / 2 - 80, green, track: 12); text("laid with love", "Baskerville-SemiBoldItalic", 78, w / 2, h / 2 - 196, green)
}
// The label glued on the lid: the title of the film.
canvas(2000, 1200, "title.png") { g, w, h in
  let green = rgb(24, 62, 40), brick = rgb(158, 16, 10)
  rgb(250, 243, 226).setFill(); g.fill(CGRect(x: 0, y: 0, width: w, height: h))
  // Border with corners cut in quarter circles.
  func frame(_ m: CGFloat, _ r: CGFloat) -> CGPath { let p = CGMutablePath(); p.move(to: CGPoint(x: m + r, y: m)); p.addLine(to: CGPoint(x: w - m - r, y: m)); p.addArc(center: CGPoint(x: w - m, y: m), radius: r, startAngle: .pi, endAngle: .pi / 2, clockwise: true); p.addLine(to: CGPoint(x: w - m, y: h - m - r)); p.addArc(center: CGPoint(x: w - m, y: h - m), radius: r, startAngle: -.pi / 2, endAngle: -.pi, clockwise: true); p.addLine(to: CGPoint(x: m + r, y: h - m)); p.addArc(center: CGPoint(x: m, y: h - m), radius: r, startAngle: 0, endAngle: -.pi / 2, clockwise: true); p.addLine(to: CGPoint(x: m, y: m + r)); p.addArc(center: CGPoint(x: m, y: m), radius: r, startAngle: .pi / 2, endAngle: 0, clockwise: true); p.closeSubpath(); return p }
  green.setStroke(); g.setLineWidth(17); g.addPath(frame(52, 74)); g.strokePath(); brick.setStroke(); g.setLineWidth(6); g.addPath(frame(82, 74)); g.strokePath()
  let x = w / 2
  // An egg between two ears of wheat.
  for s in [-1.0, 1.0] as [CGFloat] { wheat(g, x + s * 92, h - 215, 0.62, -s * 0.72, rgb(196, 134, 32)) }
  let e = CGMutablePath(); let ey = h - 232; e.move(to: CGPoint(x: x, y: ey + 72)); e.addCurve(to: CGPoint(x: x + 50, y: ey - 14), control1: CGPoint(x: x + 30, y: ey + 72), control2: CGPoint(x: x + 50, y: ey + 24)); e.addCurve(to: CGPoint(x: x, y: ey - 62), control1: CGPoint(x: x + 50, y: ey - 44), control2: CGPoint(x: x + 28, y: ey - 62)); e.addCurve(to: CGPoint(x: x - 50, y: ey - 14), control1: CGPoint(x: x - 28, y: ey - 62), control2: CGPoint(x: x - 50, y: ey - 44)); e.addCurve(to: CGPoint(x: x, y: ey + 72), control1: CGPoint(x: x - 50, y: ey + 24), control2: CGPoint(x: x - 30, y: ey + 72)); e.closeSubpath()
  g.addPath(e); green.setFill(); g.fillPath()
  text("Hen & Sons", "SnellRoundhand-Black", 162, x, h - 380, green)
  text("FREE RANGE", "Rockwell-Bold", 244, x, h - 612, brick, track: 15, squeeze: 0.88)
  green.setFill(); for s in [-1.0, 1.0] as [CGFloat] { g.fill(CGRect(x: s < 0 ? 180 : w - 180 - 250, y: h - 829, width: 250, height: 9)); g.fill(CGRect(x: s < 0 ? 180 : w - 180 - 250, y: h - 813, width: 250, height: 4)) }
  text("SIX  FRESH  EGGS", "Copperplate-Bold", 92, x, h - 818, green, track: 10)
  text("laid with love", "Baskerville-SemiBoldItalic", 92, x, h - 952, green)
  // A rubber stamp somebody put on in a hurry.
  g.saveGState(); g.translateBy(x: 1580, y: 242); g.rotate(by: 9 * .pi / 180); g.setAlpha(0.80); let violet = rgb(74, 52, 140); g.beginTransparencyLayer(auxiliaryInfo: nil)
  violet.setStroke(); g.setLineWidth(9); g.addPath(CGPath(roundedRect: CGRect(x: -232, y: -92, width: 464, height: 184), cornerWidth: 26, cornerHeight: 26, transform: nil)); g.strokePath()
  text("BEST BEFORE", "AmericanTypewriter-Bold", 51, 0, 40, violet, track: 3); text("SUN 07:58", "AmericanTypewriter-Bold", 76, 0, -32, violet, track: 4)
  // Dry spots where the rubber did not touch.
  g.setBlendMode(.destinationOut); var seed: UInt64 = 7; func dice() -> CGFloat { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return CGFloat(seed >> 40) / CGFloat(1 << 24) }
  for _ in 0..<2600 { let r = 0.8 + 3.4 * pow(dice(), 5); g.setFillColor(CGColor(gray: 0, alpha: 0.35 + 0.6 * dice())); g.fillEllipse(in: CGRect(x: -240 + 480 * dice(), y: -100 + 200 * dice(), width: 2 * r, height: 2 * r)) }
  g.setFillColor(CGColor(gray: 0, alpha: 0.30)); g.fillEllipse(in: CGRect(x: -330, y: -190, width: 300, height: 190))
  g.endTransparencyLayer(); g.restoreGState()
}
