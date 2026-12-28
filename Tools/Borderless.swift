import AppKit
// Draw each macOS representation separately, snapping the small glyph to pixels.
guard CommandLine.arguments.count == 2 else { throw CocoaError(.fileWriteInvalidFileName) }
let folder = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
for points in [16,32,128,256,512] {
    for scale in [1,2] {
        let n = points * scale
        guard let rep = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:n,pixelsHigh:n,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0),
        let context = NSGraphicsContext(bitmapImageRep:rep) else { throw CocoaError(.fileWriteUnknown) }
        NSGraphicsContext.current = context
        let c = context.cgContext
        c.scaleBy(x:CGFloat(n)/1024,y:CGFloat(n)/1024)
        let small = n <= 32
        let box = CGRect(x:100,y:100,width:824,height:824)
        let tile = CGPath(roundedRect:box,cornerWidth:188,cornerHeight:188,transform:nil)
        c.saveGState()
        c.setShadow(offset:CGSize(width:0,height:-10),blur:18,color:NSColor.black.withAlphaComponent(0.24).cgColor)
        c.addPath(tile); c.setFillColor(NSColor.white.cgColor); c.fillPath()
        c.restoreGState()
        func card(_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat,_ radius:CGFloat,_ shade:CGFloat) {
            c.setFillColor(gray:shade,alpha:1)
            c.addPath(CGPath(roundedRect:CGRect(x:x,y:y,width:w,height:h),cornerWidth:radius,cornerHeight:radius,transform:nil))
            c.fillPath()
        }
        card(320,356,500,432,90,0)
        let edge: CGFloat = small ? 48:32
        card(320+edge,356+edge,500-2*edge,432-2*edge,90-edge,1)
        card(184,210,554,510,112,0)
        card(184+edge,210+edge,554-2*edge,510-2*edge,112-edge,1)
        if !small {
            for x in [272,318,364] { card(CGFloat(x),612,30,30,15,0.04) }
        }
        c.setLineCap(.round); c.setLineJoin(.round)
        c.setStrokeColor(gray:0.02,alpha:1)
        c.setLineWidth(small ? 72:56)
        let x:CGFloat = small ? 448:457
        let y:CGFloat = small ? 352:372
        c.move(to:CGPoint(x:x,y:small ? 570:548))
        c.addLine(to:CGPoint(x:x,y:y))
        c.strokePath()
        c.move(to:CGPoint(x:x-108,y:y+100))
        c.addLine(to:CGPoint(x:x,y:y-6))
        c.addLine(to:CGPoint(x:x+108,y:y+100))
        c.strokePath()
        NSGraphicsContext.current = nil
        let name = "icon_\(points)x\(points)"+(scale==2 ? "@2x":"")+".png"
        guard let data = rep.representation(using:.png,properties:[:]) else { throw CocoaError(.fileWriteUnknown) }
        try data.write(to:folder.appendingPathComponent(name))
    }
}
