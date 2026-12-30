import AppKit

let ink = NSColor(srgbRed: 0.082, green: 0.090, blue: 0.110, alpha: 1)
let ember = NSColor(srgbRed: 0.86, green: 0.30, blue: 0.22, alpha: 1)
let paper = NSColor(srgbRed: 0.96, green: 0.945, blue: 0.918, alpha: 1)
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
func fill(_ c: CGContext, _ color: NSColor) { c.setFillColor(color.cgColor); c.fill(CGRect(x: 0, y: 0, width: S, height: S)) }
func bar(_ c: CGContext, _ r: CGRect, _ color: NSColor) {
    c.setFillColor(color.cgColor)
    c.addPath(CGPath(roundedRect: r, cornerWidth: min(r.width, r.height) / 2, cornerHeight: min(r.width, r.height) / 2, transform: nil))
    c.fillPath()
}
func arc(_ c: CGContext, _ center: CGPoint, _ radius: CGFloat, _ from: CGFloat, _ to: CGFloat, _ width: CGFloat, _ color: NSColor) {
    c.setStrokeColor(color.cgColor); c.setLineWidth(width); c.setLineCap(.round)
    c.addArc(center: center, radius: radius, startAngle: from * .pi / 180, endAngle: to * .pi / 180, clockwise: false)
    c.strokePath()
}

// A: sound becomes writing. Voice bars on the left settle into lines of text on the right.
render("A_wave_to_lines") { c in
    fill(c, ink)
    let heights: [CGFloat] = [150, 330, 520, 260, 400]
    for (i, h) in heights.enumerated() {
        bar(c, CGRect(x: 170 + CGFloat(i) * 84, y: 512 - h / 2, width: 48, height: h), ember)
    }
    let widths: [CGFloat] = [250, 250, 150]
    for (i, w) in widths.enumerated() {
        bar(c, CGRect(x: 610, y: 512 + 98 - CGFloat(i) * 122, width: w, height: 48), paper)
    }
}

// B: the quiet dot. A record dot that has already written its lines; light, calm, sits quietly on a home screen.
render("B_dot_and_lines") { c in
    fill(c, paper)
    c.setFillColor(ember.cgColor)
    c.fillEllipse(in: CGRect(x: 190, y: 560, width: 190, height: 190))
    bar(c, CGRect(x: 440, y: 628, width: 394, height: 54), ink)
    bar(c, CGRect(x: 190, y: 440, width: 644, height: 54), ink)
    bar(c, CGRect(x: 190, y: 300, width: 420, height: 54), ink)
}

// C: the ear. Two arcs and a dot: something small that listens.
render("C_ear") { c in
    fill(c, ember)
    let center = CGPoint(x: 512, y: 540)
    arc(c, center, 250, -35, 215, 84, paper)
    arc(c, center, 118, -20, 160, 84, paper)
    c.setStrokeColor(paper.cgColor); c.setLineWidth(84); c.setLineCap(.round)
    let end = CGPoint(x: center.x + 250 * cos(-35 * .pi / 180), y: center.y + 250 * sin(-35 * .pi / 180))
    c.move(to: end)
    c.addQuadCurve(to: CGPoint(x: 470, y: 190), control: CGPoint(x: 660, y: 230))
    c.strokePath()
}

// D: what was said. A speech mark whose inside is a voice.
render("D_quote") { c in
    fill(c, ink)
    c.setFillColor(paper.cgColor)
    let bubble = CGMutablePath()
    bubble.addRoundedRect(in: CGRect(x: 170, y: 330, width: 684, height: 470), cornerWidth: 130, cornerHeight: 130)
    bubble.move(to: CGPoint(x: 300, y: 350)); bubble.addLine(to: CGPoint(x: 270, y: 190)); bubble.addLine(to: CGPoint(x: 450, y: 340)); bubble.closeSubpath()
    c.addPath(bubble); c.fillPath()
    let heights: [CGFloat] = [110, 230, 320, 180, 270, 130]
    for (i, h) in heights.enumerated() {
        bar(c, CGRect(x: 292 + CGFloat(i) * 80, y: 565 - h / 2, width: 44, height: h), ember)
    }
}

// E: the letter. The first letter of a Hindi name, with a voice underline.
render("E_letter") { c in
    fill(c, ink)
    let font = NSFont(name: "KohinoorDevanagari-Semibold", size: 560) ?? NSFont.systemFont(ofSize: 560, weight: .semibold)
    let text = NSAttributedString(string: "क", attributes: [.font: font, .foregroundColor: paper])
    let size = text.size()
    text.draw(at: CGPoint(x: (S - size.width) / 2, y: 250))
    let heights: [CGFloat] = [40, 78, 54, 96, 46, 70, 40]
    for (i, h) in heights.enumerated() {
        bar(c, CGRect(x: 352 + CGFloat(i) * 48, y: 190 - h / 2, width: 26, height: h), ember)
    }
}
