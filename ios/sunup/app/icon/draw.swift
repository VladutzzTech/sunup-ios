// Draws the app icon on a 16 x 16 grid, like a block texture:
//   swift ios/sunup/app/icon/draw.swift ios/sunup/app/icon/AppIcon.png [size]
import CoreGraphics
import Foundation
import ImageIO

let side = CommandLine.arguments.count > 2 ? Int(CommandLine.arguments[2])! : 1024
let space = CGColorSpace(name: CGColorSpace.sRGB)!
// No alpha channel: iOS rounds the corners itself.
let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                        space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
let cell = CGFloat(side) / 16

func fill(_ hex: UInt32, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) {
    context.setFillColor(CGColor(colorSpace: space, components: [
        CGFloat(hex >> 16 & 255) / 255, CGFloat(hex >> 8 & 255) / 255, CGFloat(hex & 255) / 255, 1])!)
    // Rows count from the top.
    context.fill(CGRect(x: x * cell, y: (16 - y - height) * cell, width: width * cell, height: height * cell))
}

// Sky, in bands that warm toward the water.
for (hex, y, height) in [(0x12233F, 0, 3), (0x27375A, 3, 2), (0x55506F, 5, 2), (0x9A6268, 7, 2),
                         (0xE08A5C, 9, 1)] as [(UInt32, CGFloat, CGFloat)] {
    fill(hex, 0, y, 16, height)
}
// Low hills at the edges, clear of the sun.
for (x, y, width) in [(0, 7, 1), (1, 8, 1), (2, 9, 1), (13, 9, 1), (14, 8, 2)]
    as [(CGFloat, CGFloat, CGFloat)] {
    fill(0x2C2442, x, y, width, 10 - y)
}
// The sun, warmer toward the water line that cuts it.
fill(0xFFF0D2, 4, 3, 8, 3)
fill(0xFFDFA6, 4, 6, 8, 2)
fill(0xFFC67C, 4, 8, 8, 2)
// Water, and the sun's reflection breaking up.
fill(0x0B1730, 0, 10, 16, 6)
fill(0xFFB66B, 4, 11, 8, 1)
fill(0xC97658, 5, 13, 6, 1)
fill(0x6B4A58, 6, 14.75, 4, 0.5)

let url = URL(fileURLWithPath: CommandLine.arguments[1])
let file = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
CGImageDestinationAddImage(file, context.makeImage()!, nil)
guard CGImageDestinationFinalize(file) else { fatalError("could not write \(url.path)") }
