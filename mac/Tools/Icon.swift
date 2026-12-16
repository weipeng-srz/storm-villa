import AppKit
import ImageIO
import UniformTypeIdentifiers

// A monolithic overhanging roof, its light caught by rain on the pool.
func artwork(_ size:Int) -> CGImage {
    let ctx=CGContext(data:nil,width:size,height:size,bitsPerComponent:8,bytesPerRow:0,
                      space:CGColorSpace(name:CGColorSpace.sRGB)!,
                      bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.scaleBy(x:CGFloat(size)/1024,y:CGFloat(size)/1024)
    func rgb(_ v:Int,_ a:CGFloat=1)->CGColor {
        CGColor(srgbRed:CGFloat((v>>16)&255)/255,green:CGFloat((v>>8)&255)/255,blue:CGFloat(v&255)/255,alpha:a)
    }
    func line(_ p:[CGFloat],_ hex:Int,_ width:CGFloat,_ alpha:CGFloat=1){
        ctx.setLineWidth(width);ctx.setStrokeColor(rgb(hex,alpha))
        ctx.beginPath();ctx.move(to:CGPoint(x:p[0],y:p[1]))
        for i in stride(from:2,to:p.count,by:2){ctx.addLine(to:CGPoint(x:p[i],y:p[i+1]))}
        ctx.strokePath()
    }
    func path(_ p:[CGFloat]){
        ctx.beginPath();ctx.move(to:CGPoint(x:p[0],y:p[1]))
        for i in stride(from:2,to:p.count,by:2){ctx.addLine(to:CGPoint(x:p[i],y:p[i+1]))}
        ctx.closePath()
    }
    func poly(_ p:[CGFloat],_ hex:Int){path(p);ctx.setFillColor(rgb(hex));ctx.fillPath()}
    func gradient(_ v:[Int],_ a:CGFloat,_ b:CGFloat){
        let g=CGGradient(colorsSpace:nil,colors:v.map{rgb($0)} as CFArray,locations:nil)!
        ctx.drawLinearGradient(g,start:CGPoint(x:0,y:a),end:CGPoint(x:0,y:b),options:[.drawsBeforeStartLocation,.drawsAfterEndLocation])
    }
    let tile=CGPath(roundedRect:CGRect(x:88,y:88,width:848,height:848),cornerWidth:196,cornerHeight:196,transform:nil)
    ctx.saveGState()
    ctx.setShadow(offset:CGSize(width:0,height:-9),blur:21,color:rgb(0x001425,0.54))
    ctx.addPath(tile);ctx.setFillColor(rgb(0x102336));ctx.fillPath()
    ctx.restoreGState()
    ctx.addPath(tile);ctx.clip()
    gradient([0xb4d0cc,0x4b8397,0x1c475e,0x142b42],382,924)
    var state:UInt64=752355
    func rng()->CGFloat{state=state &* 2862933555777941757 &+ 3037000493;return CGFloat((state>>25)&65535)/65535}
    for _ in 0..<(size>100 ? 245:35) {
        let x:CGFloat = 80+rng()*900,y=335+rng()*680,s=18+125*rng()
        line([x,y,x-0.41*s,y-s],0xb1ecfb,1.2+2*rng(),0.17+0.25*rng())
    }
    poly([70,440,156,505,228,470,313,526,476,370,71,352],0x437383)
    poly([69,510,136,479,183,463,289,411,482,369,49,320],0x204a60)
    ctx.saveGState();ctx.clip(to:CGRect(x:0,y:0,width:1024,height:369))
    gradient([0x052536,0x0f4359,0x20728a,0x60b9c1],92,370)
    for _ in 0..<130 {
        let x:CGFloat=rng()*990,y=50+rng()*318
        line([x,y,x+17+45*rng(),y],0x95e6e7,1+rng()*4,0.04+0.3*rng())
    }
    for _ in 0..<(size>80 ? 140:40) {
        let x:CGFloat=505+rng()*276,y=120+rng()*272
        line([x,y,x+15+96*rng(),y],0xffb361,1+rng()*9,0.72*(y-120)/270)
    }
    ctx.restoreGState()
    poly([263,620,673,745,982,668,982,626,677,677,263,573],0x092031)
    poly([263,573,677,677,972,626,972,600,678,634,389,562],0x83452f)
    poly([412,570,678,634,986,600,986,349,412,375],0x0a1e2e)
    ctx.saveGState()
    path([444,557,661,608,660,386,443,393]);ctx.clip()
    gradient([0xfb8e3b,0xffda8d,0xffecc2],373,590)
    ctx.restoreGState()
    poly([710,607,954,578,954,350,710,383],0xcf6d36)
    for x:CGFloat in [784,839,893,932] {line([x,605,x,372],0x3c2925,12)}
    line([531,596,531,390],0x3e3431,13)
    line([347,570,680,648,960,611],0xffcc83,7)
    poly([298,407,671,386,968,360,978,295,652,334,298,365],0x05192a)
    line([298,406,674,384,939,361],0xefa661,5)
    ctx.addPath(tile);ctx.setStrokeColor(rgb(0xd5ecff,0.25));ctx.setLineWidth(7);ctx.strokePath()
    return ctx.makeImage()!
}
let path=URL(fileURLWithPath:CommandLine.arguments[1])
try FileManager.default.createDirectory(at:path,withIntermediateDirectories:true)
for n in [16,32,128,256,512] {
    for scale in [1,2] {
        let name="icon_\(n)x\(n)"+(scale==2 ? "@2x":"")+".png"
        let url=path.appendingPathComponent(name)
        let dest=CGImageDestinationCreateWithURL(url as CFURL,UTType.png.identifier as CFString,1,nil)!
        CGImageDestinationAddImage(dest,artwork(n*scale),nil)
        if !CGImageDestinationFinalize(dest){fatalError("PNG encoding failed")}
    }
}
