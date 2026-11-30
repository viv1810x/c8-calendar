// Renders the 1024×1024 app icon: `swift tools/make_icon.swift <out.png>`
import AppKit

let size = 1024.0
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon.png"
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext

func rgb(_ hex: Int, _ a: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: a)
}

// Background gradient
let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [rgb(0x3D7BF7), rgb(0x5546D8)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: size), end: CGPoint(x: size, y: 0), options: [])

// Calendar card
let card = CGRect(x: 172, y: 170, width: 680, height: 650)
ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 40, color: rgb(0x000000, 0.28))
ctx.addPath(CGPath(roundedRect: card, cornerWidth: 96, cornerHeight: 96, transform: nil))
ctx.setFillColor(rgb(0xFFFFFF)); ctx.fillPath()
ctx.setShadow(offset: .zero, blur: 0, color: nil)

// Header band
ctx.saveGState()
ctx.addPath(CGPath(roundedRect: card, cornerWidth: 96, cornerHeight: 96, transform: nil)); ctx.clip()
ctx.setFillColor(rgb(0xE5484D)); ctx.fill(CGRect(x: card.minX, y: card.maxY - 170, width: card.width, height: 170))
ctx.restoreGState()

// Binder rings
for x in [330.0, 694.0] {
    ctx.addPath(CGPath(roundedRect: CGRect(x: x - 26, y: card.maxY - 60, width: 52, height: 120), cornerWidth: 26, cornerHeight: 26, transform: nil))
    ctx.setFillColor(rgb(0xF2F2F7)); ctx.fillPath()
}

// Day grid 4×3 with event bars
let cols = 4, rows = 3
let gx = card.minX + 70, gy = card.minY + 70, cw = (card.width - 140) / CGFloat(cols), rh = (card.height - 170 - 120) / CGFloat(rows)
let colors = [0x3D7BF7, 0x30A46C, 0xF76B15, 0x8E4EC6]
for r in 0..<rows {
    for c in 0..<cols {
        let rect = CGRect(x: gx + CGFloat(c) * cw + 10, y: gy + CGFloat(r) * rh + 12, width: cw - 20, height: rh - 24)
        let highlighted = (r == 1 && c == 2)
        ctx.addPath(CGPath(roundedRect: rect, cornerWidth: 22, cornerHeight: 22, transform: nil))
        ctx.setFillColor(highlighted ? rgb(0x3D7BF7) : rgb(0xEEF0F5)); ctx.fillPath()
        if !highlighted && (r + c) % 2 == 0 {
            let bar = CGRect(x: rect.minX + 14, y: rect.minY + 16, width: rect.width - 28, height: 18)
            ctx.addPath(CGPath(roundedRect: bar, cornerWidth: 9, cornerHeight: 9, transform: nil))
            ctx.setFillColor(rgb(colors[(r * cols + c) % colors.count])); ctx.fillPath()
        }
    }
}

NSGraphicsContext.current = nil
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("wrote \(out)")
