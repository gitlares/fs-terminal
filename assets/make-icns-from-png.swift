// FS Terminal: assets/fs-terminal-icon-source.png (an opaque square with the rounded tile drawn
// edge to edge) -> a 1024px macOS icon: the tile clipped out of its white corners, centered on
// Apple's 824px grid with transparency around it.
//   swiftc -O assets/make-icns-from-png.swift -o /tmp/mkicon && /tmp/mkicon SRC OUT.png
import AppKit

let args = CommandLine.arguments
guard args.count == 3, let src = NSImage(contentsOfFile: args[1]),
      let cg = src.cgImage(forProposedRect: nil, context: nil, hints: nil) else { fatalError("usage: mkicon SRC OUT") }
let w = CGFloat(cg.width)
// The tile inside the source: a small white margin all round; clipped a little inside it.
let inset = w * 0.012
let tile = CGRect(x: inset, y: inset, width: w - 2 * inset, height: w - 2 * inset)
let size = 1024, art: CGFloat = 824, pad = (1024 - art) / 2
let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.interpolationQuality = .high
let dst = CGRect(x: pad, y: pad, width: art, height: art)
let radius = art * 0.2237  // Apple's continuous-corner tile
ctx.addPath(CGPath(roundedRect: dst, cornerWidth: radius, cornerHeight: radius, transform: nil))
ctx.clip()
// Map the source's tile rect onto dst.
let scale = art / tile.width
ctx.draw(cg, in: CGRect(x: dst.minX - tile.minX * scale, y: dst.minY - tile.minY * scale, width: w * scale, height: w * scale))
let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[2]))
