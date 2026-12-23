// Generate a standalone icon from geometry using only macOS system libraries.
import AppKit

let destination = URL(fileURLWithPath:"Shared/Assets.xcassets/AppIcon.appiconset")
try FileManager.default.createDirectory(at:destination,withIntermediateDirectories:true)
let json = #"{"images":[{"filename":"Community.png","idiom":"universal","platform":"ios","size":"1024x1024"}],"info":{"author":"xcode","version":1}}"#
try Data(json.utf8).write(to:destination.appendingPathComponent("Contents.json"))
try Data(#"{"info":{"author":"xcode","version":1}}"#.utf8).write(to:destination.deletingLastPathComponent().appendingPathComponent("Contents.json"))
let space = CGColorSpace(name:CGColorSpace.sRGB)!
let canvas = CGContext(data:nil,width:1024,height:1024,bitsPerComponent:8,bytesPerRow:0,space:space,bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
func tint(_ red:CGFloat,_ green:CGFloat,_ blue:CGFloat) -> CGColor {
    CGColor(colorSpace:space,components:[red,green,blue,1])!
}
let bg = CGGradient(colorsSpace:space,colors:[tint(0.025,0.05,0.14),tint(0.04,0.24,0.32)] as CFArray,locations:nil)!
canvas.drawLinearGradient(bg,start:.zero,end:CGPoint(x:1024,y:1024),options:[])
canvas.setLineCap(.round)
canvas.setLineWidth(54)
canvas.setStrokeColor(tint(0.22,0.89,1))
canvas.addArc(center:CGPoint(x:512,y:512),radius:349,startAngle:0.65,endAngle:5.63,clockwise:false)
canvas.strokePath()
canvas.setStrokeColor(tint(0.93,1,1))
for (index,h) in [48,124,215,108,67,122,46].enumerated() {
    let x = 302+index*84
    canvas.move(to:CGPoint(x:x,y:512-h))
    canvas.addLine(to:CGPoint(x:x,y:512+h))
    canvas.strokePath()
}
let bitmap = NSBitmapImageRep(cgImage:canvas.makeImage()!)
try bitmap.representation(using:.png,properties:[:])!.write(to:destination.appendingPathComponent("Community.png"))
