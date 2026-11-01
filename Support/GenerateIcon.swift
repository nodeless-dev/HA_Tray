import AppKit
import Foundation
import ImageIO

guard (2...3).contains(CommandLine.arguments.count) else {
    fputs("Usage: GenerateIcon <output.png> [output.icns]\n", stderr)
    exit(2)
}

let canvasSize = NSSize(width: 1024, height: 1024)
let image = NSImage(size: canvasSize)
image.lockFocus()

guard let context = NSGraphicsContext.current?.cgContext else {
    image.unlockFocus()
    fputs("Unable to create graphics context\n", stderr)
    exit(1)
}

context.setAllowsAntialiasing(true)
context.setShouldAntialias(true)

let background = NSBezierPath(
    roundedRect: NSRect(x: 48, y: 48, width: 928, height: 928),
    xRadius: 224,
    yRadius: 224
)
let gradient = NSGradient(
    starting: NSColor(calibratedRed: 0.26, green: 0.65, blue: 1, alpha: 1),
    ending: NSColor(calibratedRed: 0.03, green: 0.35, blue: 0.82, alpha: 1)
)!
gradient.draw(in: background, angle: -45)

NSColor.white.withAlphaComponent(0.12).setFill()
NSBezierPath(ovalIn: NSRect(x: 212, y: 200, width: 600, height: 600)).fill()

context.saveGState()
let shadow = NSShadow()
shadow.shadowColor = NSColor(calibratedRed: 0, green: 0.18, blue: 0.45, alpha: 0.32)
shadow.shadowBlurRadius = 30
shadow.shadowOffset = NSSize(width: 0, height: -24)
shadow.set()

let roof = NSBezierPath()
roof.move(to: NSPoint(x: 260, y: 526))
roof.line(to: NSPoint(x: 512, y: 740))
roof.line(to: NSPoint(x: 764, y: 526))
roof.lineWidth = 72
roof.lineCapStyle = .round
roof.lineJoinStyle = .round

let walls = NSBezierPath()
walls.move(to: NSPoint(x: 326, y: 564))
walls.line(to: NSPoint(x: 326, y: 280))
walls.line(to: NSPoint(x: 698, y: 280))
walls.line(to: NSPoint(x: 698, y: 564))
walls.lineWidth = 72
walls.lineCapStyle = .round
walls.lineJoinStyle = .round

let door = NSBezierPath()
door.move(to: NSPoint(x: 448, y: 280))
door.line(to: NSPoint(x: 448, y: 450))
door.line(to: NSPoint(x: 576, y: 450))
door.line(to: NSPoint(x: 576, y: 280))
door.lineWidth = 58
door.lineCapStyle = .round
door.lineJoinStyle = .round

NSColor.white.setStroke()
roof.stroke()
walls.stroke()
door.stroke()
context.restoreGState()

NSColor.white.setFill()
NSBezierPath(ovalIn: NSRect(x: 704, y: 708, width: 92, height: 92)).fill()

let rayCenter = NSPoint(x: 750, y: 754)
let rays: [(NSPoint, NSPoint)] = [
    (NSPoint(x: rayCenter.x, y: 839), NSPoint(x: rayCenter.x, y: 882)),
    (NSPoint(x: rayCenter.x, y: 626), NSPoint(x: rayCenter.x, y: 669)),
    (NSPoint(x: 665, y: rayCenter.y), NSPoint(x: 622, y: rayCenter.y)),
    (NSPoint(x: 835, y: rayCenter.y), NSPoint(x: 878, y: rayCenter.y)),
    (NSPoint(x: 690, y: 814), NSPoint(x: 660, y: 844)),
    (NSPoint(x: 810, y: 694), NSPoint(x: 840, y: 664)),
    (NSPoint(x: 810, y: 814), NSPoint(x: 840, y: 844)),
    (NSPoint(x: 690, y: 694), NSPoint(x: 660, y: 664))
]
let rayPath = NSBezierPath()
rayPath.lineWidth = 24
rayPath.lineCapStyle = .round
for (start, end) in rays {
    rayPath.move(to: start)
    rayPath.line(to: end)
}
NSColor.white.setStroke()
rayPath.stroke()

image.unlockFocus()
guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    fputs("Unable to render icon\n", stderr)
    exit(1)
}
let bitmap = NSBitmapImageRep(cgImage: cgImage)
guard let png = bitmap.representation(using: .png, properties: [:]) else {
    fputs("Unable to encode icon\n", stderr)
    exit(1)
}
try png.write(to: URL(fileURLWithPath: CommandLine.arguments[1]), options: .atomic)

if CommandLine.arguments.count == 3 {
    let destinationURL = URL(fileURLWithPath: CommandLine.arguments[2]) as CFURL
    guard let destination = CGImageDestinationCreateWithURL(
        destinationURL,
        "com.apple.icns" as CFString,
        7,
        nil
    ) else {
        fputs("Unable to create ICNS destination\n", stderr)
        exit(1)
    }

    for pixels in [16, 32, 64, 128, 256, 512, 1024] {
        guard let colorSpace = cgImage.colorSpace,
              let scaledContext = CGContext(
                data: nil,
                width: pixels,
                height: pixels,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            fputs("Unable to scale ICNS representation\n", stderr)
            exit(1)
        }
        scaledContext.interpolationQuality = .high
        scaledContext.draw(cgImage, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
        guard let representation = scaledContext.makeImage() else {
            fputs("Unable to render ICNS representation\n", stderr)
            exit(1)
        }
        CGImageDestinationAddImage(destination, representation, nil)
    }

    guard CGImageDestinationFinalize(destination) else {
        fputs("Unable to encode ICNS file\n", stderr)
        exit(1)
    }
}
