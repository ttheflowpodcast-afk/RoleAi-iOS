import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let folder = URL(fileURLWithPath:"Sources/Assets.xcassets",isDirectory:true)
let icons = folder.appendingPathComponent("AppIcon.appiconset",isDirectory:true)
try FileManager.default.createDirectory(at:icons,withIntermediateDirectories:true)
try #"{"info":{"author":"Resona","version":1}}"#.write(to:folder.appendingPathComponent("Contents.json"),atomically:true,encoding:.utf8)
try #"{"images":[{"filename":"Resona.png","idiom":"universal","platform":"ios","size":"1024x1024"}],"info":{"author":"Resona","version":1}}"#.write(to:icons.appendingPathComponent("Contents.json"),atomically:true,encoding:.utf8)
let canvas = CGContext(data:nil,width:1024,height:1024,bitsPerComponent:8,bytesPerRow:4096,
                       space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
canvas.setFillColor(CGColor(red:0.025,green:0.08,blue:0.08,alpha:1))
canvas.fill(CGRect(x:0,y:0,width:1024,height:1024))
canvas.setLineWidth(89)
canvas.setLineCap(.round)
canvas.setLineJoin(.round)
let bars: [(CGFloat,CGFloat,CGFloat)] = [(194,449,542),(321,348,689),(448,245,773),(575,351,682),(702,441,593),(829,470,524)]
for (index,bar) in bars.enumerated() {
    let shade = index < 3 ? CGColor(red:0.94,green:1,blue:0.98,alpha:1) : CGColor(red:0.42,green:0.95,blue:0.80,alpha:1)
    canvas.setStrokeColor(shade)
    canvas.move(to:CGPoint(x:bar.0,y:bar.1))
    canvas.addLine(to:CGPoint(x:bar.0,y:bar.2))
    canvas.strokePath()
}
canvas.move(to:CGPoint(x:575,y:351))
canvas.addCurve(to:CGPoint(x:760,y:245),control1:CGPoint(x:628,y:266),control2:CGPoint(x:694,y:245))
canvas.strokePath()
let destination = CGImageDestinationCreateWithURL(icons.appendingPathComponent("Resona.png") as CFURL,UTType.png.identifier as CFString,1,nil)!
CGImageDestinationAddImage(destination,canvas.makeImage()!,nil)
precondition(CGImageDestinationFinalize(destination))
