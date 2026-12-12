import AppKit
import CoreGraphics
import Foundation
let folder=URL(fileURLWithPath:CommandLine.arguments[1])
let cs=CGColorSpaceCreateDeviceRGB()
func rgb(_ r:Double,_ g:Double,_ b:Double)->CGColor{ CGColor(red:r,green:g,blue:b,alpha:1) }
for pt in [16,32,128,256,512] {
    for scale in [1,2] {
        let n=pt*scale
        let c=CGContext(data:nil,width:n,height:n,bitsPerComponent:8,bytesPerRow:0,space:cs,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.scaleBy(x:CGFloat(n)/512,y:CGFloat(n)/512)
        func box(_ rect:CGRect,_ r:CGFloat,_ color:CGColor){
            c.setFillColor(color);c.addPath(CGPath(roundedRect:rect,cornerWidth:r,cornerHeight:r,transform:nil));c.fillPath()
        }
        box(CGRect(x:37,y:34,width:438,height:438),100,rgb(0.06,0.19,0.27))
        box(CGRect(x:37,y:42,width:438,height:438),100,rgb(0.06,0.30,0.32))
        box(CGRect(x:105,y:159,width:141,height:203),23,rgb(0.43,0.91,0.76))
        box(CGRect(x:105,y:153,width:300,height:180),25,rgb(0.43,0.91,0.76))
        box(CGRect(x:124,y:156,width:260,height:152),14,rgb(0.91,1,0.98))
        box(CGRect(x:101,y:143,width:308,height:141),22,rgb(0.16,0.73,0.64))
        c.setLineCap(.round);c.setStrokeColor(rgb(0.04,0.22,0.28));c.setLineWidth(42)
        c.move(to:CGPoint(x:307,y:183));c.addLine(to:CGPoint(x:374,y:115));c.strokePath()
        c.setFillColor(rgb(0.035,0.28,0.32));c.fillEllipse(in:CGRect(x:194,y:165,width:148,height:148))
        c.setStrokeColor(rgb(1,1,1));c.setLineWidth(25)
        c.move(to:CGPoint(x:311,y:185));c.addLine(to:CGPoint(x:376,y:120));c.strokePath()
        c.strokeEllipse(in:CGRect(x:196,y:168,width:143,height:143))
        let suffix=scale==2 ? "@2x":""
        let image=NSBitmapImageRep(cgImage:c.makeImage()!)
        try image.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent("icon_\(pt)x\(pt)\(suffix).png"))
    }
}
