// Draws an SVG into a square PNG with no alpha channel (iOS refuses app
// icons that have one). Usage: swift render.swift icon.svg out.png 1024
import AppKit

let args = CommandLine.arguments
guard args.count == 4, let size = Int(args[3]), size > 0,
      let image = NSImage(contentsOfFile: args[1]) else {
  FileHandle.standardError.write("usage: swift render.swift <in.svg> <out.png> <pixels>\n".data(using: .utf8)!)
  exit(64)
}
guard let context = CGContext(
  data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
  space: CGColorSpace(name: CGColorSpace.sRGB)!,
  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
) else { exit(70) }
context.interpolationQuality = .high
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
image.draw(in: NSRect(x: 0, y: 0, width: size, height: size))
NSGraphicsContext.restoreGraphicsState()
guard let drawn = context.makeImage(),
      let png = NSBitmapImageRep(cgImage: drawn).representation(using: .png, properties: [:]) else { exit(70) }
try png.write(to: URL(fileURLWithPath: args[2]))
