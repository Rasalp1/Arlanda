#!/usr/bin/env swift
import Cocoa

let scriptUrl = URL(fileURLWithPath: #filePath)
let repoRoot = scriptUrl.deletingLastPathComponent().deletingLastPathComponent()
let resourcesDir = repoRoot.appendingPathComponent("Resources").path
let svgPath = "\(resourcesDir)/AppIcon.svg"

try! FileManager.default.createDirectory(atPath: resourcesDir, withIntermediateDirectories: true)

guard let svgData = try? Data(contentsOf: URL(fileURLWithPath: svgPath)),
      let svgImage = NSImage(data: svgData) else {
    fatalError("Failed to load vector SVG at \(svgPath)")
}

// Render exact 72 DPI transparent PNG (matching Manageur / Skiller / Workflow)
func renderTransparentPNG(size: Int) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .calibratedRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    rep.size = NSSize(width: size, height: size)

    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx

    let cgCtx = ctx.cgContext
    cgCtx.clear(CGRect(x: 0, y: 0, width: size, height: size))

    // Draw SVG centered with ~10% padding on each side
    let padding = CGFloat(size) * 0.10
    let drawSize = CGFloat(size) - (padding * 2.0)
    let drawRect = CGRect(x: padding, y: padding, width: drawSize, height: drawSize)
    svgImage.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0)

    NSGraphicsContext.restoreGraphicsState()

    return rep.representation(using: .png, properties: [:])!
}

// 1. Save master 1024x1024 PNG
let masterPng = renderTransparentPNG(size: 1024)
let pngPath = "\(resourcesDir)/AppIcon.png"
try! masterPng.write(to: URL(fileURLWithPath: pngPath))
print("Saved AppIcon.png (1024x1024, 72 DPI, transparent)")

// Verify corner pixel is fully transparent
if let verifyRep = NSBitmapImageRep(data: masterPng) {
    let cornerAlpha = verifyRep.colorAt(x: 0, y: 0)?.alphaComponent ?? -1
    print("  Corner alpha: \(cornerAlpha)")
}

// 2. Create .iconset with all sizes
let iconsetDir = "/tmp/Arlanda.iconset"
try? FileManager.default.removeItem(atPath: iconsetDir)
try! FileManager.default.createDirectory(atPath: iconsetDir, withIntermediateDirectories: true)

let sizes: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for (name, pixelSize) in sizes {
    let png = renderTransparentPNG(size: pixelSize)
    try! png.write(to: URL(fileURLWithPath: "\(iconsetDir)/\(name)"))
}
print("Created iconset with \(sizes.count) sizes")

// 3. Compile .icns via iconutil
let icnsPath = "\(resourcesDir)/AppIcon.icns"
let iconutilProc = Process()
iconutilProc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutilProc.arguments = ["-c", "icns", iconsetDir, "-o", icnsPath]
try! iconutilProc.run()
iconutilProc.waitUntilExit()
guard iconutilProc.terminationStatus == 0 else {
    fatalError("iconutil failed with exit code \(iconutilProc.terminationStatus)")
}

try? FileManager.default.removeItem(atPath: iconsetDir)
let icnsSize = (try? FileManager.default.attributesOfItem(atPath: icnsPath)[.size] as? Int) ?? 0
print("Compiled AppIcon.icns (\(icnsSize) bytes) at \(icnsPath)")
