import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let output = CommandLine.arguments.dropFirst().first ?? ""
guard !output.isEmpty else { fatalError("Usage: render_app_icon.swift <output.png>") }

let side = 1024
let colorSpace = CGColorSpaceCreateDeviceRGB()
guard let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
                          bytesPerRow: 0, space: colorSpace,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
    fatalError("Could not create icon drawing context")
}
let bounds = CGRect(x: 0, y: 0, width: side, height: side)

func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(red: r, green: g, blue: b, alpha: a)
}
func stroke(_ path: CGPath, _ color: CGColor, _ width: CGFloat) {
    ctx.saveGState()
    ctx.setStrokeColor(color)
    ctx.setLineWidth(width)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.addPath(path)
    ctx.strokePath()
    ctx.restoreGState()
}
func dot(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) {
    let rect = CGRect(x: x-radius, y: y-radius, width: radius*2, height: radius*2)
    ctx.setFillColor(color(0.20, 0.91, 1))
    ctx.fillEllipse(in: rect)
    ctx.setFillColor(color(0.86, 1, 1))
    ctx.fillEllipse(in: rect.insetBy(dx: radius*0.35, dy: radius*0.35))
}

let bg = CGGradient(colorsSpace: colorSpace,
                    colors: [color(0.004,0.012,0.035), color(0.008,0.035,0.085)] as CFArray,
                    locations: [0,1])!
ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: 1024), end: CGPoint(x: 1024, y: 0), options: [])
ctx.setFillColor(color(0.02,0.30,0.55,0.14))
ctx.fillEllipse(in: CGRect(x: 150, y: 145, width: 724, height: 724))

// Symmetrical neural-brain outline.
let left = CGMutablePath()
left.move(to: CGPoint(x: 510, y: 820))
left.addCurve(to: CGPoint(x: 350, y: 835), control1: CGPoint(x: 435, y: 850), control2: CGPoint(x: 390, y: 860))
left.addCurve(to: CGPoint(x: 250, y: 750), control1: CGPoint(x: 285, y: 825), control2: CGPoint(x: 250, y: 800))
left.addCurve(to: CGPoint(x: 205, y: 630), control1: CGPoint(x: 185, y: 710), control2: CGPoint(x: 180, y: 670))
left.addCurve(to: CGPoint(x: 235, y: 500), control1: CGPoint(x: 185, y: 575), control2: CGPoint(x: 195, y: 535))
left.addCurve(to: CGPoint(x: 270, y: 380), control1: CGPoint(x: 240, y: 445), control2: CGPoint(x: 240, y: 415))
left.addCurve(to: CGPoint(x: 375, y: 300), control1: CGPoint(x: 285, y: 315), control2: CGPoint(x: 330, y: 280))
left.addCurve(to: CGPoint(x: 505, y: 330), control1: CGPoint(x: 420, y: 275), control2: CGPoint(x: 465, y: 300))
let right = CGMutablePath()
right.move(to: CGPoint(x: 514, y: 820))
right.addCurve(to: CGPoint(x: 674, y: 835), control1: CGPoint(x: 589, y: 850), control2: CGPoint(x: 634, y: 860))
right.addCurve(to: CGPoint(x: 774, y: 750), control1: CGPoint(x: 739, y: 825), control2: CGPoint(x: 774, y: 800))
right.addCurve(to: CGPoint(x: 819, y: 630), control1: CGPoint(x: 839, y: 710), control2: CGPoint(x: 844, y: 670))
right.addCurve(to: CGPoint(x: 789, y: 500), control1: CGPoint(x: 839, y: 575), control2: CGPoint(x: 829, y: 535))
right.addCurve(to: CGPoint(x: 754, y: 380), control1: CGPoint(x: 784, y: 445), control2: CGPoint(x: 784, y: 415))
right.addCurve(to: CGPoint(x: 649, y: 300), control1: CGPoint(x: 739, y: 315), control2: CGPoint(x: 694, y: 280))
right.addCurve(to: CGPoint(x: 519, y: 330), control1: CGPoint(x: 604, y: 275), control2: CGPoint(x: 559, y: 300))
for path in [left,right] {
    stroke(path, color(0.0,0.55,1,0.22), 34)
    stroke(path, color(0.02,0.72,1), 13)
}

// Neural circuit traces and nodes.
let traces: [[CGPoint]] = [
    [CGPoint(x:340,y:690),CGPoint(x:340,y:590),CGPoint(x:285,y:535),CGPoint(x:285,y:465)],
    [CGPoint(x:410,y:750),CGPoint(x:410,y:650),CGPoint(x:455,y:605),CGPoint(x:455,y:535)],
    [CGPoint(x:335,y:380),CGPoint(x:390,y:430),CGPoint(x:390,y:500)],
    [CGPoint(x:684,y:690),CGPoint(x:684,y:590),CGPoint(x:739,y:535),CGPoint(x:739,y:465)],
    [CGPoint(x:614,y:750),CGPoint(x:614,y:650),CGPoint(x:569,y:605),CGPoint(x:569,y:535)],
    [CGPoint(x:689,y:380),CGPoint(x:634,y:430),CGPoint(x:634,y:500)]
]
for points in traces {
    let p = CGMutablePath()
    p.move(to: points[0])
    for point in points.dropFirst() { p.addLine(to: point) }
    stroke(p, color(0.0,0.56,1,0.3), 17)
    stroke(p, color(0.08,0.78,1), 7)
    dot(points[0].x, points[0].y, 13)
    dot(points.last!.x, points.last!.y, 12)
}

// Four-point compass star at the center.
let star = CGMutablePath()
star.move(to: CGPoint(x:512,y:790))
star.addCurve(to: CGPoint(x:552,y:552), control1: CGPoint(x:530,y:700), control2: CGPoint(x:535,y:575))
star.addCurve(to: CGPoint(x:790,y:512), control1: CGPoint(x:575,y:535), control2: CGPoint(x:700,y:530))
star.addCurve(to: CGPoint(x:552,y:472), control1: CGPoint(x:700,y:494), control2: CGPoint(x:575,y:489))
star.addCurve(to: CGPoint(x:512,y:234), control1: CGPoint(x:535,y:449), control2: CGPoint(x:530,y:324))
star.addCurve(to: CGPoint(x:472,y:472), control1: CGPoint(x:489,y:324), control2: CGPoint(x:494,y:449))
star.addCurve(to: CGPoint(x:234,y:512), control1: CGPoint(x:449,y:489), control2: CGPoint(x:324,y:494))
star.addCurve(to: CGPoint(x:472,y:552), control1: CGPoint(x:324,y:530), control2: CGPoint(x:449,y:535))
star.addCurve(to: CGPoint(x:512,y:790), control1: CGPoint(x:489,y:575), control2: CGPoint(x:494,y:700))
star.closeSubpath()
ctx.saveGState()
ctx.setShadow(offset: .zero, blur: 28, color: color(0.0,0.70,1,0.9))
ctx.setFillColor(color(0.92,0.99,1))
ctx.addPath(star)
ctx.fillPath()
ctx.restoreGState()
stroke(star, color(0.0,0.70,1), 8)

guard let cgImage = ctx.makeImage() else { fatalError("Could not render icon") }
let url = URL(fileURLWithPath: output)
try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
    fatalError("Could not create PNG destination")
}
CGImageDestinationAddImage(destination, cgImage, nil)
guard CGImageDestinationFinalize(destination) else { fatalError("Could not write AppIcon.png") }
print("Generated 1024x1024 STARK AppIcon at \(output)")
