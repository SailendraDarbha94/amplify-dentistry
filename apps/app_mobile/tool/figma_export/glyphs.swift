import Foundation
import CoreText
import CoreGraphics

// Prints the outlines of the icons the screens use as SVG path data, so the
// Figma board can draw each icon as a vector that can be recoloured.
// usage: swift glyphs.swift <font file> <codepoints.json>
// output: JSON {ascent, descent, glyphs: {<code point>: <svg path>}}, in a
// 1000-unit em box with y pointing down.
let args = CommandLine.arguments
let fontURL = URL(fileURLWithPath: args[1]) as CFURL
let cps = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: args[2]))) as! [Int]
guard let provider = CGDataProvider(url: fontURL), let cg = CGFont(provider) else { fatalError("font") }
let font = CTFontCreateWithGraphicsFont(cg, 1000, nil, nil)
let ascent = CTFontGetAscent(font), descent = CTFontGetDescent(font)
var glyphs: [String: String] = [:]
for cp in cps {
  guard let scalar = Unicode.Scalar(cp) else { continue }
  let utf16 = Array(String(Character(scalar)).utf16)
  var g = [CGGlyph](repeating: 0, count: utf16.count)
  guard CTFontGetGlyphsForCharacters(font, utf16, &g, utf16.count), g[0] != 0 else { continue }
  guard let path = CTFontCreatePathForGlyph(font, g[0], nil) else { continue }
  var d = ""
  path.applyWithBlock { el in
    let p = el.pointee.points
    func f(_ pt: CGPoint) -> String { String(format: "%.1f %.1f", pt.x, ascent - pt.y) }
    switch el.pointee.type {
    case .moveToPoint: d += "M\(f(p[0]))"
    case .addLineToPoint: d += "L\(f(p[0]))"
    case .addQuadCurveToPoint: d += "Q\(f(p[0])) \(f(p[1]))"
    case .addCurveToPoint: d += "C\(f(p[0])) \(f(p[1])) \(f(p[2]))"
    case .closeSubpath: d += "Z"
    @unknown default: break
    }
  }
  glyphs[String(cp)] = d
}
let out: [String: Any] = ["ascent": ascent, "descent": descent, "glyphs": glyphs]
print(String(data: try JSONSerialization.data(withJSONObject: out), encoding: .utf8)!)
