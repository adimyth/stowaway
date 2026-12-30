import AppKit

// Lighter icons (second round). Usage: swift make_icons2.swift <output folder>
func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: a) }
// the app's own ink, recording red and paper (Palette in Sources/App/Theme.swift)
let ink = rgb(0.106, 0.102, 0.090)
let ember = rgb(0.898, 0.282, 0.176)
let emberLight = rgb(0.95, 0.43, 0.30)
let emberDeep = rgb(0.80, 0.24, 0.17)
let paper = rgb(0.965, 0.948, 0.910)
let paperDeep = rgb(0.940, 0.916, 0.868)
let S: CGFloat = 1024
let out = CommandLine.arguments[1]

func render(_ name: String, _ draw: (CGContext) -> Void) {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(S), pixelsHigh: Int(S), bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let g = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = g
    draw(g.cgContext)
    g.flushGraphics()
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/\(name).png"))
}
func gradient(_ c: CGContext, _ top: NSColor, _ bottom: NSColor, in rect: CGRect? = nil) {
    let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [top.cgColor, bottom.cgColor] as CFArray, locations: [0, 1])!
    let r = rect ?? CGRect(x: 0, y: 0, width: S, height: S)
    c.drawLinearGradient(g, start: CGPoint(x: r.midX, y: r.maxY), end: CGPoint(x: r.midX, y: r.minY), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
}
func bar(_ c: CGContext, _ r: CGRect, _ color: NSColor) {
    c.setFillColor(color.cgColor)
    c.addPath(CGPath(roundedRect: r, cornerWidth: min(r.width, r.height) / 2, cornerHeight: min(r.width, r.height) / 2, transform: nil))
    c.fillPath()
}
/// The mark: voice bars on the left settling into lines of text on the right.
func mark(_ c: CGContext, bars: NSColor, lines: NSColor, scale k: CGFloat = 1, center: CGPoint = CGPoint(x: 512, y: 512)) {
    let heights: [CGFloat] = [150, 330, 520, 260, 400]
    let x0 = center.x - 345 * k
    for (i, h) in heights.enumerated() {
        bar(c, CGRect(x: x0 + CGFloat(i) * 84 * k, y: center.y - h * k / 2, width: 48 * k, height: h * k), bars)
    }
    let widths: [CGFloat] = [250, 250, 150]
    for (i, w) in widths.enumerated() {
        bar(c, CGRect(x: x0 + 440 * k, y: center.y + (98 - CGFloat(i) * 122) * k, width: w * k, height: 48 * k), lines)
    }
}

// F: the same mark on warm paper, like the inside of the app.
render("F_paper") { c in
    gradient(c, paper, paperDeep)
    mark(c, bars: ember, lines: ink)
}

// G: ember all over, the mark in cream. Bright on any wallpaper.
render("G_ember") { c in
    gradient(c, emberLight, emberDeep)
    mark(c, bars: paper, lines: paper.withAlphaComponent(0.78))
}

// H: a record dot that carries the mark.
render("H_dot") { c in
    gradient(c, paper, paperDeep)
    let circle = CGRect(x: 512 - 372, y: 512 - 372, width: 744, height: 744)
    c.saveGState()
    c.addEllipse(in: circle); c.clip()
    gradient(c, emberLight, emberDeep, in: circle)
    c.restoreGState()
    mark(c, bars: paper, lines: paper.withAlphaComponent(0.8), scale: 0.66)
}

// I: tucked away. A voice riding along in a pocket.
render("I_pocket") { c in
    gradient(c, paper, paperDeep)
    let heights: [CGFloat] = [190, 330, 250, 420, 290, 160]
    for (i, h) in heights.enumerated() {
        bar(c, CGRect(x: 289 + CGFloat(i) * 80, y: 400, width: 46, height: 170 + h), ink)
    }
    let pocket = CGMutablePath()
    let l: CGFloat = 212, r: CGFloat = 812, top: CGFloat = 540, bottom: CGFloat = 170, round: CGFloat = 170, lip: CGFloat = 36
    pocket.move(to: CGPoint(x: l, y: top - lip))
    pocket.addQuadCurve(to: CGPoint(x: l + lip, y: top), control: CGPoint(x: l, y: top))
    pocket.addLine(to: CGPoint(x: r - lip, y: top))
    pocket.addQuadCurve(to: CGPoint(x: r, y: top - lip), control: CGPoint(x: r, y: top))
    pocket.addLine(to: CGPoint(x: r, y: bottom + round))
    pocket.addQuadCurve(to: CGPoint(x: r - round, y: bottom), control: CGPoint(x: r, y: bottom))
    pocket.addLine(to: CGPoint(x: l + round, y: bottom))
    pocket.addQuadCurve(to: CGPoint(x: l, y: bottom + round), control: CGPoint(x: l, y: bottom))
    pocket.closeSubpath()
    c.saveGState()
    c.addPath(pocket); c.clip()
    gradient(c, emberLight, emberDeep, in: CGRect(x: l, y: bottom, width: r - l, height: top - bottom))
    c.restoreGState()
    // the stitching
    c.setStrokeColor(paper.withAlphaComponent(0.85).cgColor)
    c.setLineWidth(12); c.setLineCap(.round); c.setLineDash(phase: 0, lengths: [34, 30])
    c.move(to: CGPoint(x: l + 56, y: top - 62)); c.addLine(to: CGPoint(x: r - 56, y: top - 62))
    c.strokePath()
}
