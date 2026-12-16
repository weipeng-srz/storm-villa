import AppKit
import QuartzCore

// Native overlays are composited above the Metal image. H hides them
// completely and off-screen camera captures always omit them.
private extension NSColor {
    static let linen=NSColor(srgbRed:0.958,green:0.951,blue:0.907,alpha:1)
    static let ember=NSColor(srgbRed:0.969,green:0.752,blue:0.461,alpha:1)
    static let mist=NSColor(srgbRed:0.653,green:0.725,blue:0.774,alpha:1)
    static let abyss=NSColor(srgbRed:0.039,green:0.071,blue:0.092,alpha:0.886)
}
final class Overlay:NSView {
    override var isFlipped:Bool{true}
    override func hitTest(_ point:NSPoint)->NSView?{nil}
    var choices=[String]()
    var state=PlayerState()
    var settings=GameOptions()
    var metalFX=false, canRest=false, frozen=false
    var paused=false
    var clean=false
    var mode=0
    var hover = -1
    var hint=""
    var messageUntil:Double=0
    var tipUntil:Double=0
    private(set) var clicks=[(NSRect,Int)]()
    var loading="准备场景"
    var failed=false
    var timing=""
    func say(_ text:String,duration:Double=2.5){
        hint=text;messageUntil=CACurrentMediaTime()+duration;needsDisplay=true
    }
    func show(){
        let now=CACurrentMediaTime()
        if tipUntil < now+0.45 { needsDisplay=true }
        tipUntil=now+3.4
    }
    func id(at p:NSPoint)->Int{clicks.reversed().first(where:{$0.0.contains(p)})?.1 ?? -1}
    private func box(_ r:NSRect,_ color:NSColor,_ radius:CGFloat=0,border:NSColor?=nil){
        let p=NSBezierPath(roundedRect:r,xRadius:radius,yRadius:radius)
        color.setFill();p.fill()
        if let border {border.setStroke();p.lineWidth=0.8;p.stroke()}
    }
    @discardableResult private func label(_ text:String,_ x:CGFloat,_ y:CGFloat,_ size:CGFloat,
                              _ color:NSColor = .linen,_ weight:NSFont.Weight = .regular,
                              track:CGFloat=0,center:Bool=false,serif:Bool=false)->CGFloat{
        let f=serif ? (NSFont(name:"Songti SC Bold",size:size) ?? NSFont.systemFont(ofSize:size,weight:weight))
                  : NSFont.systemFont(ofSize:size,weight:weight)
        let style:[NSAttributedString.Key:Any]=[.font:f,.foregroundColor:color,.kern:track]
        let width=(text as NSString).size(withAttributes:style).width
        (text as NSString).draw(at:NSPoint(x:center ? x-width/2:x,y:y),withAttributes:style)
        return width
    }
    private func icon(_ name:String,at center:NSPoint,size:CGFloat=16,color:NSColor = .linen){
        guard let image=NSImage(systemSymbolName:name,accessibilityDescription:nil)?
            .withSymbolConfiguration(.init(pointSize:size,weight:.regular))?
            .withSymbolConfiguration(.init(paletteColors:[color])) else{return}
        image.draw(in:NSRect(x:center.x-image.size.width/2,y:center.y-image.size.height/2,width:image.size.width,height:image.size.height),
                   from:.zero,operation:.sourceOver,fraction:1,respectFlipped:true,hints:nil)
    }
    private func panel(_ rect:NSRect){
        let shadow=NSShadow()
        shadow.shadowColor=NSColor.black.withAlphaComponent(0.23)
        shadow.shadowBlurRadius=22;shadow.shadowOffset=NSSize(width:0,height:-5)
        NSGraphicsContext.saveGraphicsState()
        shadow.set()
        box(rect,.abyss,17,border:NSColor.white.withAlphaComponent(0.146))
        NSGraphicsContext.restoreGraphicsState()
    }
    private func button(_ text:String,_ pos:NSRect,_ id:Int,selected:Bool=false,mid:Bool=false){
        clicks.append((pos,id))
        let tint: NSColor  = selected ? .ember:.linen
        if selected || hover==id {box(pos,tint.withAlphaComponent(selected ? 0.151:0.104),7)}
        label(text,mid ? pos.midX:pos.minX+12,pos.midY-10.2,14,tint,.medium,center:mid)
    }
    override func draw(_ dirtyRect:NSRect){
        super.draw(dirtyRect)
        clicks.removeAll(keepingCapacity:true)
        let w=bounds.width,h=bounds.height,cx=w*0.5,cy=h*0.5
        let now=CACurrentMediaTime()
        if !loading.isEmpty {
            NSGradient(starting:NSColor(srgbRed:0.027,green:0.06,blue:0.091,alpha:1),
                       ending:NSColor(srgbRed:0.122,green:0.191,blue:0.22,alpha:1))?.draw(in:bounds,angle:-90)
            icon("cloud.heavyrain",at:.init(x:cx,y:cy-76),size:23,color:.mist)
            label("岬雨",cx,cy-46,43,.linen,.medium,track:10,center:true,serif:true)
            label("CAPE   RAIN",cx,cy+32,11,.mist,.medium,track:4,center:true)
            if failed {
                label("无法启动",cx,cy+75,15,.ember,.medium,center:true)
                (loading as NSString).draw(in:NSRect(x:60,y:cy+114,width:w-120,height:165),
                  withAttributes:[.font:NSFont.systemFont(ofSize:13),.foregroundColor:NSColor.linen])
            }else{label(loading,cx,h-51,12,.mist,track:1,center:true)}
            return
        }
        if clean && mode==0 && !paused {return}
        if mode==0 && !paused {
            let tip=tipUntil>now
            if tip {
                let fade=min(1,max(0,(tipUntil-now)/0.4))
                let context=NSGraphicsContext.current?.cgContext
                context?.saveGState()
                context?.setAlpha(fade)
                context?.beginTransparencyLayer(auxiliaryInfo:nil)
                let shade=NSGradient(starting:NSColor.black.withAlphaComponent(0.48),ending:NSColor.clear)
                shade?.draw(in:NSRect(x:0,y:h-154,width:w,height:154),angle:-90)
                let name=choices.indices.contains(state.place) ? choices[state.place]:""
                label("岬雨",32,h-88,29,.linen,.medium,track:3,serif:true)
                label(name,34,h-44,13,.linen,.medium,track:1.6)
                let r=NSRect(x:w-161,y:h-72,width:127,height:39)
                box(r,NSColor.abyss.withAlphaComponent(hover==80 ? 0.9:0.6),19.5,border:NSColor.white.withAlphaComponent(0.21))
                icon("square.grid.2x2",at:NSPoint(x:r.minX+24,y:r.midY),size:13)
                label("Tab   菜单",r.minX+42,r.minY+10,13,.linen,.medium)
                clicks.append((r,80))
                if w>805 {
                    let help=state.seated ? "Z  起身    ·    鼠标环顾    ·    移动键起身" : canRest ? "Z  就近坐下    ·    鼠标环顾    ·    滚轮变焦" : "WASD  行走    ·    鼠标环顾    ·    滚轮变焦    ·    Esc  释放鼠标"
                    label(help,cx,h-62,13,.linen,.medium,track:0.5,center:true)
                }
                context?.endTransparencyLayer()
                context?.restoreGState()
            }
            if messageUntil>now && !hint.isEmpty{
                let width=min(w-60,max(138,CGFloat(hint.count)*15+46))
                box(NSRect(x:cx-width/2,y:41,width:width,height:40),NSColor.abyss.withAlphaComponent(0.79),20)
                label(hint,cx,51,14,.linen,.medium,center:true)
            }
            if !timing.isEmpty {label(timing,25,37,12,.linen,.semibold)}
            return
        }
        box(bounds,NSColor.black.withAlphaComponent(0.31))
        let width=min(786,w-54), height=min(499,h-46)
        let x=cx-width/2,y=cy-height/2
        panel(NSRect(x:x,y:y,width:width,height:height))
        label("岬雨",x+27,y+18,25,.linen,.medium,track:3,serif:true)
        for (i,title) in ["地点","环境","画质","漫游","声音","摄影","操作"].enumerated(){
            button(title,.init(x:x+101+64*CGFloat(i),y:y+18,width:61,height:34),100+i,selected:mode==i+1,mid:true)
        }
        button("返回漫游  ↵",.init(x:x+width-146,y:y+18,width:124,height:34),80,mid:true)
        box(.init(x:x+24,y:y+66,width:width-48,height:1),NSColor.white.withAlphaComponent(0.111))
        if mode==1 {
            let categories=[("海岸",0..<6),("雨庭与起居",6..<12),("私室与楼梯",12..<18)]
            let cw=(width-48)/3
            let step=(height-181)/7
            for (col,g) in categories.enumerated(){
                let l=x+24+CGFloat(col)*cw
                label(g.0,l+12,y+85,12,.mist,.semibold,track:1.9)
                for index in g.1 where choices.indices.contains(index){
                    let rect=NSRect(x:l,y:y+117+CGFloat(index-g.1.lowerBound)*step,width:cw-8,height:step-4)
                    button(String(format:"%02d",index+1)+"     "+choices[index],rect,index,selected:state.place==index)
                }
            }
            if choices.count>18 {button("19     "+choices[18],.init(x:x+24,y:y+117+6*step,width:cw-8,height:step-4),18,selected:state.place==18)}
            if choices.count>19 {button("20     "+choices[19],.init(x:x+24+2*cw,y:y+117+6*step,width:cw-8,height:step-4),19,selected:state.place==19)}
            button("V    保存竖屏壁纸",.init(x:x+24,y:y+height-55,width:cw-8,height:36),84)
            button(state.touring ? "结束自动漫步":"自动漫步",.init(x:x+24+cw,y:y+height-55,width:cw-8,height:36),82,selected:state.touring)
            button(settings.muted ? "打开环境声":"静音",.init(x:x+24+cw*2,y:y+height-55,width:cw-8,height:36),83)
        }else if mode==7 {
            let lines=[("W A S D   /   方向键","移动，按住 Shift 加快脚步"),("移动鼠标   /   滚轮","环顾与变焦，Esc 释放鼠标"),
              ("1 – 9   /   Q  E","直达地点或切换到相邻地点"),("X   /   I","切换超分模式、显示实际呈现帧率与分辨率"),
              ("单击水面   /   Z","激起涟漪、就近坐下或起身"),("B   /   M","切换步行起伏与环境声"),
              ("T   /   R   /   G","自动漫步、回露台、去健身房"),("F   /   H","切换全屏、隐藏或恢复提示"),
              ("P   /   V","拍摄当前视角、导出竖屏壁纸"),("空格   /   Tab","暂停风雨与海浪、打开菜单")]
            for (i,pair) in lines.enumerated(){
                let row=CGFloat(i%5),col=CGFloat(i/5)
                let l=x+37+col*(width-43)/2
                let y0=y+87+(height-102)/5*row
                label(pair.0,l,y0,15,.ember,.medium)
                label(pair.1,l,y0+23,13,.linen)
            }
        }else {
            let block=(width-52)/2
            let step=(height-196)/5
            func rule(_ title:String,_ row:CGFloat){
                label(title,x+36,y+81+row*step,12,.mist,.semibold,track:1.7)
            }
            func group(_ items:[String],_ row:CGFloat,_ start:Int,_ selected:Int) {
                let stride=(width-56)/CGFloat(items.count)
                for (i,text) in items.enumerated(){
                    button(text,.init(x:x+28+stride*CGFloat(i),y:y+82+step*row,
                        width:stride-5,height:34),i+start,selected:i==selected,mid:true)
                }
            }
            func tracks(_ columns:[[Adjustment]],_ start:CGFloat=0){
                for (col,list) in columns.enumerated(){
                    for (i,item) in list.enumerated(){
                        let left=x+35+CGFloat(col)*block
                        let yy=y+94+(start+CGFloat(i))*step
                        let (ratio,text)=item.read(settings)
                        let accent:NSColor=hover==item.rawValue ? .linen:.ember
                        label(item.control.name,left,yy,14,.linen,.medium)
                        let track=NSRect(x:left+78,y:yy+9,width:block-178,height:3)
                        box(track,NSColor.white.withAlphaComponent(0.19),1.5)
                        box(.init(x:track.minX,y:track.minY,width:track.width*ratio,height:3),accent,1.5)
                        box(.init(x:track.minX+track.width*ratio-5.5,y:yy+5,width:11,height:11),.linen,5.5)
                        label(text,left+block-85,yy+1,12.5,.mist,.medium)
                        clicks.append((track.insetBy(dx:-7,dy:-14),item.rawValue))
                    }
                }
            }
            func actions(_ entries:[(String,Int,Bool)]){
                let cell=(width-52)/CGFloat(entries.count)
                for (i,entry) in entries.enumerated(){
                    button(entry.0,.init(x:x+26+cell*CGFloat(i),y:y+height-61,width:cell-6,height:35),
                           entry.1,selected:entry.2,mid:true)
                }
            }
            box(.init(x:x+29,y:y+height-78,width:width-58,height:1),NSColor.white.withAlphaComponent(0.10))
            switch mode {
            case 2:
                tracks([[.hour,.rain,.wind,.windAngle,.clouds],[.swell,.mist,.lightningRate,.daylight,.lamplight]],0.22)
                actions([(settings.lightning ? "雷电已开启":"开启雷电",220,settings.lightning),
                         (frozen ? "恢复风雨":"暂停风雨",227,frozen),("恢复黄昏",231,false)])
            case 3:
                rule("画质",0)
                group(["流畅","高画质","极致光追","摄影"],0.47,210,settings.quality)
                rule("显示分辨率",1.65)
                group(GameOptions.resolutionNames,2.13,240,settings.resolution)
                label("首次启动按设备自动选择默认档；重置设置恢复默认。",x+36,y+82+step*0.47+37,11,.mist)
                rule("渲染比例",3.3)
                if metalFX {
                    let option=settings.dynamicScale ? 3:settings.renderScale>0.9 ? 0:settings.renderScale>0.70 ? 1:2
                    group(["原生","MetalFX  优质","MetalFX  均衡","自动调节"],3.79,250,option)
                }else{label("当前设备仅支持原生分辨率",x+36,y+82+step*3.85,14)}
                actions([(settings.fullScreen ? "退出全屏":"进入全屏",225,settings.fullScreen),
                         ("显示帧率",232,!timing.isEmpty),("重置所有设置",223,false)])
            case 4:
                tracks([[.speed,.sensitivity,.inertia],[.fov,.motion]],0.7)
                label("走到座位附近按 Z 坐下，按移动键即可起身。",x+36,y+95+3.95*step,13,.mist)
                actions([(settings.headBob ? "步行起伏已开启":"开启步行起伏",221,settings.headBob),
                         (state.seated ? "起身":"就近坐下",226,state.seated),
                         (state.touring ? "结束漫步":"自动漫步",82,state.touring)])
            case 5:
                tracks([[.master,.rainfall,.ocean,.gusts],[.room,.steps,.thunder]],0.6)
                actions([(settings.muted ? "取消静音":"静音",222,settings.muted),("重置混音",233,false)])
            default:
                rule("无损 PNG  ·  保存到「图片 / 岬雨」",0)
                tracks([[.exposure,.fov],[.hour,.rain]],0.6)
                rule("每张照片的累积采样",3)
                group(["8 次","16 次","32 次","64 次"],3.52,260,[8,16,32,64].firstIndex(of:settings.photoSamples) ?? 1)
                actions([(settings.photoLabel+"   切换尺寸",229,false),(frozen ? "恢复风雨":"暂停风雨",227,frozen),
                         ("P   横幅",228,false),("V   竖屏壁纸",84,false),("隐藏界面",230,false)])
            }
        }
    }
}
