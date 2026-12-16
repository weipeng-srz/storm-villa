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
// One accessibility element per drawn control. VoiceOver can press buttons
// and step sliders through the same callbacks the mouse/keyboard use; the
// visual focus ring and keyboard navigation share the control ids.
final class AXControl:NSAccessibilityElement {
    var id = -1
    var role:NSAccessibility.Role = .button
    var name=""
    var value:Any?
    var hint=""
    var press:(()->Bool)?
    var increment:(()->Bool)?
    var decrement:(()->Bool)?
    override func accessibilityRole()->NSAccessibility.Role? {role}
    override func accessibilityLabel()->String? {name}
    override func accessibilityValue()->Any? {value}
    override func accessibilityHelp()->String? {hint.isEmpty ? nil:hint}
    override func accessibilityPerformPress()->Bool {press?() ?? false}
    override func accessibilityPerformIncrement()->Bool {increment?() ?? false}
    override func accessibilityPerformDecrement()->Bool {decrement?() ?? false}
}
final class Overlay:NSView {
    private struct AXItem {
        let rect:NSRect
        let id:Int
        let role:NSAccessibility.Role
        let label:String
        let value:String?
        let hint:String
        let adjustment:Adjustment?
    }
    override var isFlipped:Bool{true}
    override func hitTest(_ point:NSPoint)->NSView?{nil}
    var choices=[String]()
    var state=PlayerState()
    var settings=GameOptions()
    var metalFX=false, canRest=false, frozen=false
    var clean=false
    var mode=0
    var hover = -1
    // Keyboard focus ring id and accessibility/tool state mirrored by GameView.
    var focus = -1
    var locked=false
    var failure:FailureCopy?
    var resetArmed=false
    var statsOn=false
    var audioUnavailable=false
    var retryAvailable=true
    var hint=""
    var messageUntil:Double=0
    var tipUntil:Double=0
    private(set) var clicks=[(NSRect,Int)]()
    var loading="准备场景"
    var failed=false
    var timing=""
    // Callbacks supplied by GameView (kept as closures so the overlay never
    // owns the player or the window).
    var onActivate:((Int)->Void)?
    var onNudge:((Int,Int)->Void)?
    private var axItems=[AXItem]()
    private var axState=""
    func say(_ text:String,duration:Double=2.5){
        hint=text;messageUntil=CACurrentMediaTime()+duration;needsDisplay=true
        announce(text)
    }
    func show(){
        let now=CACurrentMediaTime()
        if tipUntil < now+0.45 { needsDisplay=true }
        // Never shorten a still-longer window (first-frame pin / smoke harness).
        tipUntil=max(tipUntil,now+3.4)
    }
    func announce(_ text:String){
        guard NSWorkspace.shared.isVoiceOverEnabled,!text.isEmpty else{return}
        NSAccessibility.post(element:self,notification:.announcementRequested,
                             userInfo:[.announcement:text,.priority:NSAccessibilityPriorityLevel.medium.rawValue])
    }
    func id(at p:NSPoint)->Int{clicks.reversed().first(where:{$0.0.contains(p)})?.1 ?? -1}
    // MARK: Focus navigation (menu only; driven by GameView.keyDown)
    func focusedAdjustment()->Adjustment? {
        guard mode>0,focus>=0 else{return nil}
        return Adjustment(rawValue:focus)
    }
    @discardableResult func cycleFocus(_ direction:Int)->Bool {
        guard mode>0 || failed,!clicks.isEmpty else{return false}
        if let i=clicks.firstIndex(where:{$0.1==focus}) {
            let n=(i+direction+clicks.count)%clicks.count
            focus=clicks[n].1
        }else{
            focus = direction >= 0 ? clicks[0].1 : clicks[clicks.count-1].1
        }
        needsDisplay=true
        return true
    }
    // Move to the nearest control in the pressed arrow direction. Up/Down
    // follow rows of the place grid and sliders; Left/Right walk a row.
    @discardableResult func moveFocus(_ dx:Int,_ dy:Int)->Bool {
        guard mode>0 || failed,!clicks.isEmpty else{return false}
        guard let current=clicks.first(where:{$0.1==focus}) else {
            // First arrow press: enter the page content (tabs + return are chrome).
            let content=clicks.dropFirst(min(8,clicks.count))
            focus=(content.first ?? clicks.first)!.1
            needsDisplay=true
            return true
        }
        let cx=current.0.midX,cy=current.0.midY
        var best:(id:Int,score:CGFloat)?
        for (rect,control) in clicks where control != focus {
            let x=rect.midX,y=rect.midY
            let dxp=x-cx,dyp=y-cy
            let primary:CGFloat,perp:CGFloat
            if dx != 0 {
                guard dx>0 ? dxp>4 : dxp < -4 else{continue}
                primary=abs(dxp);perp=abs(dyp)
            }else{
                guard dy>0 ? dyp>4 : dyp < -4 else{continue}
                primary=abs(dyp);perp=abs(dxp)
            }
            let score=primary+2.4*perp
            if best == nil || score < best!.score {best=(control,score)}
        }
        guard let best else{return false}
        focus=best.id
        needsDisplay=true
        return true
    }
    // MARK: Drawing helpers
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
    // Wrapped paragraph with an optional height budget; returns the height
    // actually occupied so the error page can lay out around it without
    // clipping on the 768x510 minimum window.
    @discardableResult private func textBlock(_ text:String,_ x:CGFloat,_ y:CGFloat,_ width:CGFloat,
                                              _ font:NSFont,_ color:NSColor,align:NSTextAlignment = .left,
                                              maxHeight:CGFloat?=nil,kern:CGFloat=0)->CGFloat {
        guard !text.isEmpty,width>1 else{return 0}
        let style=NSMutableParagraphStyle();style.alignment=align;style.lineBreakMode = .byWordWrapping
        let attrs:[NSAttributedString.Key:Any]=[.font:font,.foregroundColor:color,.paragraphStyle:style,.kern:kern]
        let options:NSString.DrawingOptions=[.usesLineFragmentOrigin,.usesFontLeading]
        let measured=(text as NSString).boundingRect(with:NSSize(width:width,height:.greatestFiniteMagnitude),options:options,attributes:attrs)
        let full=ceil(measured.height)
        if let maxHeight,maxHeight>0,full>maxHeight+1 {
            let drawRect=NSRect(x:x,y:y,width:width,height:maxHeight)
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(rect:drawRect).addClip()
            (text as NSString).draw(with:drawRect,options:[.usesLineFragmentOrigin,.usesFontLeading,.truncatesLastVisibleLine],attributes:attrs)
            NSGraphicsContext.restoreGraphicsState()
            return maxHeight
        }
        (text as NSString).draw(with:NSRect(x:x,y:y,width:width,height:full+2),options:options,attributes:attrs)
        return full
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
    private func axNote(_ text:String,_ x:CGFloat,_ y:CGFloat,_ width:CGFloat){
        axText(text,NSRect(x:x,y:y,width:min(width,640),height:16))
    }
    private func axText(_ text:String,_ rect:NSRect){
        guard !text.isEmpty else{return}
        axItems.append(AXItem(rect:rect,id:-1,role:.staticText,label:text,value:nil,hint:"",adjustment:nil))
    }
    private func button(_ text:String,_ pos:NSRect,_ id:Int,selected:Bool=false,mid:Bool=false,
                        ax:String?=nil,hint:String?=nil){
        clicks.append((pos,id))
        axItems.append(AXItem(rect:pos,id:id,role:.button,label:ax ?? text,
                              value:selected ? "已选中":nil,hint:hint ?? "按回车或空格激活",adjustment:nil))
        let tint: NSColor  = selected ? .ember:.linen
        if selected || hover==id || focus==id {box(pos,tint.withAlphaComponent(selected ? 0.151:0.104),7)}
        if focus==id {box(pos,NSColor.clear,7,border:.ember)}
        label(text,mid ? pos.midX:pos.minX+12,pos.midY-10.2,14,tint,.medium,center:mid)
    }
    private func drawToast(_ text:String,_ y:CGFloat,_ w:CGFloat,_ cx:CGFloat,_ height:CGFloat){
        let font:CGFloat = height<38 ? 12.5 : (text.count>38 ? 12.5 : text.count>28 ? 13.0 : 14.0)
        let width=min(w-36,max(150,CGFloat(text.count)*font+46))
        box(NSRect(x:cx-width/2,y:y,width:width,height:height),NSColor.abyss.withAlphaComponent(0.88),min(20,height/2),
            border:NSColor.white.withAlphaComponent(0.12))
        label(text,cx,y+(height-font*1.42)/2,font,.linen,.medium,center:true)
        axText("提示："+text,NSRect(x:cx-width/2,y:y,width:width,height:height))
    }
    // MARK: Accessibility
    override func isAccessibilityElement() -> Bool {false}
    override func accessibilityRole() -> NSAccessibility.Role? {.group}
    override func accessibilityLabel() -> String? {
        if failed {return "岬雨错误页"}
        if !loading.isEmpty {return "岬雨加载中"}
        if mode>0 {
            let pages=["地点","环境","画质","漫游","声音","摄影","操作"]
            return "岬雨菜单："+(pages.indices.contains(mode-1) ? pages[mode-1] : "设置")
        }
        if clean {return "岬雨游戏界面（已隐藏）"}
        return "岬雨游戏界面"
    }
    override func accessibilityChildren() -> [Any]? {
        var result=[AXControl]()
        for item in axItems {
            let e=AXControl()
            e.id=item.id;e.role=item.role;e.name=item.label;e.value=item.value;e.hint=item.hint
            e.setAccessibilityParent(self)
            if let window {
                e.setAccessibilityFrame(window.convertToScreen(convert(item.rect,to:nil)))
            }
            if item.role == .button, item.id >= 0 {
                e.press={ [weak self] in
                    guard let self else{return false}
                    self.onActivate?(item.id)
                    return true
                }
            }
            if item.role == .slider, let adjustment=item.adjustment {
                e.increment={ [weak self] in self?.onNudge?(adjustment.rawValue,1);return self != nil }
                e.decrement={ [weak self] in self?.onNudge?(adjustment.rawValue,-1);return self != nil }
            }
            result.append(e)
        }
        return result
    }
    private func postAXIfNeeded(){
        // Include every value a VoiceOver element can expose so a slider drag
        // (mouse), a loading-text change, a new error copy or a toast updates
        // the accessibility tree instead of leaving stale AXValue/labels.
        let sliders=Adjustment.allCases.map{String(format:"%.3f",settings[keyPath:$0.control.path])}.joined(separator:",")
        let signature="\(failed)|\(loading)|\(failure?.title ?? "")|\(failure?.summary ?? "")|\(failure?.detail ?? "")|\(hint)|\(mode)|\(clean)|\(focus)|\(resetArmed)|\(frozen)|\(statsOn)|\(audioUnavailable)|\(canRest)|\(state.place)|\(state.seated)|\(state.touring)|\(settings.quality)|\(settings.renderMode.rawValue)|\(settings.fullScreen)|\(settings.muted)|\(settings.photoSize)|\(settings.photoSamples)|\(settings.lightning)|\(settings.headBob)|\(sliders)|\(axItems.count)"
        guard signature != axState else{return}
        axState=signature
        if NSWorkspace.shared.isVoiceOverEnabled {
            NSAccessibility.post(element:self,notification:.layoutChanged)
        }
    }
    // MARK: Page drawing
    override func draw(_ dirtyRect:NSRect){
        super.draw(dirtyRect)
        clicks.removeAll(keepingCapacity:true)
        axItems.removeAll(keepingCapacity:true)
        let w=bounds.width,h=bounds.height,cx=w*0.5,cy=h*0.5
        let now=CACurrentMediaTime()
        if failed {
            drawFailure(w,h,cx,cy)
            postAXIfNeeded()
            return
        }
        if !loading.isEmpty {
            drawLoading(w,h,cx,cy)
            postAXIfNeeded()
            return
        }
        if clean && mode==0 {
            axText("界面已隐藏，按 H 显示全部界面",bounds)
            postAXIfNeeded()
            return
        }
        if mode==0 {drawRoam(w,h,cx,cy,now)} else {drawMenu(w,h,cx,cy,now)}
        postAXIfNeeded()
    }
    private func drawLoading(_ w:CGFloat,_ h:CGFloat,_ cx:CGFloat,_ cy:CGFloat){
        NSGradient(starting:NSColor(srgbRed:0.027,green:0.06,blue:0.091,alpha:1),
                   ending:NSColor(srgbRed:0.122,green:0.191,blue:0.22,alpha:1))?.draw(in:bounds,angle:-90)
        icon("cloud.heavyrain",at:.init(x:cx,y:cy-76),size:23,color:.mist)
        label("岬雨",cx,cy-46,43,.linen,.medium,track:10,center:true,serif:true)
        label("CAPE   RAIN",cx,cy+32,11,.mist,.medium,track:4,center:true)
        let bottom=max(24,h-98)
        let height=textBlock(loading,40,bottom,w-80,NSFont.systemFont(ofSize:12.5,weight:.medium),.mist,
                             align:.center,maxHeight:max(24,h-bottom-16))
        axText(loading,NSRect(x:40,y:bottom,width:w-80,height:max(20,height)))
    }
    private func drawFailure(_ w:CGFloat,_ h:CGFloat,_ cx:CGFloat,_ cy:CGFloat){
        NSGradient(starting:NSColor(srgbRed:0.027,green:0.06,blue:0.091,alpha:1),
                   ending:NSColor(srgbRed:0.122,green:0.191,blue:0.22,alpha:1))?.draw(in:bounds,angle:-90)
        let copy=failure ?? FailureCopy(kind:.startup,detail:loading.isEmpty ? "未知错误":loading)
        let margin:CGFloat=28
        let colW=min(w-margin*2,680)
        let left=cx-colW/2
        var top:CGFloat=18
        icon("exclamationmark.triangle",at:.init(x:cx,y:top+13),size:22,color:.ember)
        top+=30
        let titleFont=NSFont.systemFont(ofSize:26,weight:.semibold)
        let titleWidth=(copy.title as NSString).size(withAttributes:[.font:titleFont,.kern:1]).width
        (copy.title as NSString).draw(at:NSPoint(x:cx-titleWidth/2,y:top),
            withAttributes:[.font:titleFont,.foregroundColor:NSColor.linen,.kern:1])
        axText(copy.title,NSRect(x:cx-titleWidth/2,y:top,width:titleWidth+8,height:34))
        top+=38
        let summaryH=textBlock(copy.summary,left,top,colW,NSFont.systemFont(ofSize:15,weight:.medium),.linen,align:.center)
        axText(copy.summary,NSRect(x:left,y:top,width:colW,height:summaryH))
        top+=summaryH+8
        let hintH=textBlock(copy.hint,left,top,colW,NSFont.systemFont(ofSize:13,weight:.regular),.mist,align:.center)
        axText(copy.hint,NSRect(x:left,y:top,width:colW,height:hintH))
        top+=hintH+12
        // Buttons pinned to the bottom so a long error never pushes them off
        // screen; detail gets whatever height remains between summary and row.
        let reveal=copy.logPath != nil
        let buttons:[(String,Int)]=(retryAvailable ? [("重试",900)]:[]) + (reveal ? [("在 Finder 中显示日志",901)]:[]) + [("退出",902)]
        let bw:CGFloat=176,bh:CGFloat=34,gap:CGFloat=12
        let totalW=CGFloat(buttons.count)*bw+CGFloat(max(0,buttons.count-1))*gap
        let buttonsY=max(top+12,h-56)
        var bx=cx-totalW/2
        let buttonHints:[Int:String]=[900:"重试载入（R）",901:"在 Finder 中显示日志（L）",902:"退出应用"]
        for (title,id) in buttons {
            button(title,NSRect(x:bx,y:buttonsY,width:bw,height:bh),id,mid:true,
                   hint:buttonHints[id] ?? "按回车或空格激活")
            bx+=bw+gap
        }
        if buttonsY+38<=h-18 {
            label("Tab / 方向键 选择   ·   回车 / 空格 激活   ·   R 重试   ·   L 显示日志",
                  cx,h-17,9.5,.mist,track:0.3,center:true)
        }
        let boxTop=top
        let boxBottom=max(boxTop+34,buttonsY-12)
        let boxH=boxBottom-boxTop
        guard boxH>=40 else{return}
        box(NSRect(x:left,y:boxTop,width:colW,height:boxH),NSColor.black.withAlphaComponent(0.34),10,
            border:NSColor.white.withAlphaComponent(0.14))
        var ty=boxTop+10
        label("技术详情",left+14,ty,11,.mist,.semibold)
        ty+=17
        if let path=copy.logPath, !path.isEmpty {
            let pFont=NSFont.monospacedSystemFont(ofSize:10.5,weight:.regular)
            let maxW=colW-28
            let attrs:[NSAttributedString.Key:Any]=[.font:pFont,.foregroundColor:NSColor.mist]
            let shown=(path as NSString).abbreviatingWithTildeInPath
            var text=shown
            if (text as NSString).size(withAttributes:attrs).width>maxW {
                let suffix="…"+(path as NSString).lastPathComponent
                text=String(shown.prefix(max(6,36-suffix.count)))+suffix
            }
            (text as NSString).draw(at:NSPoint(x:left+14,y:ty),withAttributes:attrs)
            axText("日志："+path,NSRect(x:left+14,y:ty,width:maxW,height:14))
            ty+=16
        }
        let detail=copy.detail.isEmpty ? "无附加信息":copy.detail
        let detailH=max(18,boxBottom-ty-10)
        textBlock(detail,left+14,ty,colW-28,NSFont.monospacedSystemFont(ofSize:10.5,weight:.regular),.linen,
                  align:.left,maxHeight:detailH)
        axText(detail,NSRect(x:left+14,y:ty,width:colW-28,height:detailH))
    }
    private func drawRoam(_ w:CGFloat,_ h:CGFloat,_ cx:CGFloat,_ cy:CGFloat,_ now:Double){
        let tip=tipUntil>now
        if frozen {
            // Persistent pause indicator: the toast expires, so a frozen world
            // stays visibly marked (Space resumes; movement/tour are held).
            let badge="已暂停风雨与海浪 · 移动/自动漫步暂停 · 空格恢复"
            let size:CGFloat=11.5
            let f=NSFont.systemFont(ofSize:size,weight:.medium)
            let bw=(badge as NSString).size(withAttributes:[.font:f]).width+26
            box(NSRect(x:20,y:18,width:bw,height:26),NSColor.abyss.withAlphaComponent(0.68),13,
                border:NSColor.ember.withAlphaComponent(0.36))
            label(badge,33,24,size,.ember,.medium)
            axText(badge,NSRect(x:20,y:18,width:bw,height:26))
        }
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
            axText("岬雨",NSRect(x:32,y:h-92,width:120,height:34))
            axText(name,NSRect(x:34,y:h-48,width:240,height:20))
            // The pill is a hint while the pointer is captured (a click then
            // targets the screen centre, marked by the reticle below). With a
            // free cursor it is clickable and hoverable like any control.
            let r=NSRect(x:w-161,y:h-72,width:127,height:39)
            let clickable = !locked
            box(r,NSColor.abyss.withAlphaComponent(clickable && hover==80 ? 0.9:0.6),19.5,
                border:NSColor.white.withAlphaComponent(0.21))
            icon("square.grid.2x2",at:NSPoint(x:r.minX+24,y:r.midY),size:13)
            label("Tab   菜单",r.minX+42,r.minY+10,13,.linen,.medium)
            if clickable {clicks.append((r,80))}
            axItems.append(AXItem(rect:r,id:80,role:.button,label:"Tab 菜单",value:nil,
                                  hint:"打开设置菜单（Tab）",adjustment:nil))
            if w>805 {
                let help:String
                if state.touring {help="T  结束自动漫步    ·    空格  冻结/恢复风雨与海浪    ·    Tab  菜单"}
                else if state.seated {help="Z  起身    ·    鼠标环顾    ·    滚轮变焦    ·    单击水面（画面中心）"}
                else if canRest {help="Z  就近坐下    ·    鼠标环顾    ·    滚轮变焦    ·    单击水面（画面中心）"}
                else {help="WASD  行走    ·    鼠标环顾    ·    滚轮变焦    ·    单击水面（画面中心）    ·    Esc  释放鼠标"}
                label(help,cx,h-62,13,.linen,.medium,track:0.5,center:true)
                axText(help,NSRect(x:60,y:h-66,width:w-120,height:18))
            }
            if locked {
                // Under pointer lock a click probes the centre ray; mark it so
                // "click the water" has a visible target while the tip is up.
                box(NSRect(x:cx-1.5,y:cy-1.5,width:3,height:3),NSColor.linen.withAlphaComponent(0.74),1.5)
                box(NSRect(x:cx-7,y:cy-0.5,width:14,height:1),NSColor.linen.withAlphaComponent(0.28),0)
                box(NSRect(x:cx-0.5,y:cy-7,width:1,height:14),NSColor.linen.withAlphaComponent(0.28),0)
            }
            context?.endTransparencyLayer()
            context?.restoreGState()
        }
        if messageUntil>now && !hint.isEmpty {drawToast(hint,41,w,cx,40)}
        if !timing.isEmpty {
            // Keep the timing readout clear of a visible toast instead of
            // letting the two lines overlap in a narrow window.
            let ty=(messageUntil>now && !hint.isEmpty) ? 86 : h-26
            label(timing,25,ty,12,.linen,.semibold)
            axText(timing,NSRect(x:25,y:ty-2,width:min(w-50,620),height:16))
        }
    }
    private func drawMenu(_ w:CGFloat,_ h:CGFloat,_ cx:CGFloat,_ cy:CGFloat,_ now:Double){
        box(bounds,NSColor.black.withAlphaComponent(0.31))
        let width=min(786,w-54), height=min(499,h-46)
        let x=cx-width/2,y=cy-height/2
        panel(NSRect(x:x,y:y,width:width,height:height))
        label("岬雨",x+27,y+18,25,.linen,.medium,track:3,serif:true)
        let pages=["地点","环境","画质","漫游","声音","摄影","操作"]
        for (i,title) in pages.enumerated(){
            button(title,.init(x:x+101+64*CGFloat(i),y:y+18,width:61,height:34),100+i,selected:mode==i+1,mid:true,
                   ax:title+"页签",hint:"切换到"+title+"页")
        }
        button("返回漫游  ↵",.init(x:x+width-146,y:y+18,width:124,height:34),80,mid:true,
               ax:"返回漫游",hint:"关闭菜单并返回漫游（Esc）")
        box(.init(x:x+24,y:y+66,width:width-48,height:1),NSColor.white.withAlphaComponent(0.111))
        let block=(width-52)/2
        let step=(height-196)/5
        func rule(_ title:String,_ row:CGFloat){
            label(title,x+36,y+81+row*step,12,.mist,.semibold,track:1.7)
        }
        func group(_ items:[String],_ row:CGFloat,_ start:Int,_ selected:Int,
                   ax:[String]?=nil,hint:String?=nil){
            let stride=(width-56)/CGFloat(items.count)
            for (i,text) in items.enumerated(){
                button(text,.init(x:x+28+stride*CGFloat(i),y:y+82+step*row,
                    width:stride-5,height:34),i+start,selected:i==selected,mid:true,
                    ax:(ax != nil && i<ax!.count) ? ax![i] : nil,hint:hint)
            }
        }
        func tracks(_ columns:[[Adjustment]],_ start:CGFloat=0){
            for (col,list) in columns.enumerated(){
                for (i,item) in list.enumerated(){
                    let left=x+35+CGFloat(col)*block
                    let yy=y+94+(start+CGFloat(i))*step
                    let (ratio,text)=item.read(settings)
                    let focused=focus==item.rawValue
                    let accent:NSColor=(hover==item.rawValue || focused) ? .linen:.ember
                    let rowRect=NSRect(x:left-8,y:yy-5,width:block-20,height:27)
                    if focused {box(rowRect,NSColor.clear,8,border:.ember)}
                    label(item.control.name,left,yy,14,.linen,.medium)
                    let track=NSRect(x:left+78,y:yy+9,width:block-178,height:3)
                    box(track,NSColor.white.withAlphaComponent(0.19),1.5)
                    box(.init(x:track.minX,y:track.minY,width:track.width*ratio,height:3),accent,1.5)
                    box(.init(x:track.minX+track.width*ratio-5.5,y:yy+5,width:11,height:11),.linen,5.5)
                    label(text,left+block-85,yy+1,12.5,.mist,.medium)
                    clicks.append((track.insetBy(dx:-7,dy:-14),item.rawValue))
                    axItems.append(AXItem(rect:rowRect,id:item.rawValue,role:.slider,label:item.accessibilityLabel,
                                          value:item.accessibilityValue(settings),hint:item.accessibilityHint,
                                          adjustment:item))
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
        case 1:
            // Places: three classified columns (coast / rain court & living /
            // private wing & stairs), 19th/20th on the third column's last row.
            let categories=[("海岸",0..<6),("雨庭与起居",6..<12),("私室与楼梯",12..<18)]
            let cw=(width-48)/3
            let placeStep=(height-181)/7
            for (col,g) in categories.enumerated(){
                let l=x+24+CGFloat(col)*cw
                label(g.0,l+12,y+85,12,.mist,.semibold,track:1.9)
                axText(g.0,NSRect(x:l+12,y:y+82,width:cw-20,height:18))
                for index in g.1 where choices.indices.contains(index){
                    let rect=NSRect(x:l,y:y+117+CGFloat(index-g.1.lowerBound)*placeStep,width:cw-8,height:placeStep-4)
                    button(String(format:"%02d",index+1)+"     "+choices[index],rect,index,selected:state.place==index,
                           ax:"第\(index+1)处 \(choices[index])",hint:"跳转到该地点并返回漫游")
                }
            }
            if choices.count>18 {
                button("19     "+choices[18],.init(x:x+24,y:y+117+6*placeStep,width:cw-8,height:placeStep-4),18,
                       selected:state.place==18,ax:"第19处 \(choices[18])",hint:"跳转到该地点并返回漫游")
            }
            if choices.count>19 {
                button("20     "+choices[19],.init(x:x+24+2*cw,y:y+117+6*placeStep,width:cw-8,height:placeStep-4),19,
                       selected:state.place==19,ax:"第20处 \(choices[19])",hint:"跳转到该地点并返回漫游")
            }
            let cell=(width-48)/2
            button(state.touring ? "结束自动漫步":"自动漫步",.init(x:x+24,y:y+height-55,width:cell-8,height:36),82,
                   selected:state.touring,ax:state.touring ? "结束自动漫步":"自动漫步",hint:"自动漫步会先回到 5 号观景机位")
            button(settings.muted ? "打开环境声":(audioUnavailable ? "音频设备不可用":"静音"),
                   .init(x:x+24+cell,y:y+height-55,width:cell-8,height:36),83,selected:settings.muted,
                   ax:settings.muted ? "打开环境声":(audioUnavailable ? "音频设备不可用，点击静音或检查输出设备":"静音"),
                   hint:settings.muted ? "恢复环境声":"静音环境声")
        case 2:
            tracks([[.hour,.rain,.wind,.windAngle,.clouds],[.swell,.mist,.lightningRate,.daylight,.lamplight]],0.22)
            actions([(settings.lightning ? "雷电已开启":"开启雷电",220,settings.lightning),
                     (frozen ? UXCopy.resumeWorld:UXCopy.pauseWorld,227,frozen),
                     ("恢复黄昏",231,false)])
        case 3:
            rule("画质",0)
            group(["流畅","高画质","极致光追","摄影"],0.47,210,settings.quality,
                  ax:["流畅画质","高画质","极致光追","摄影画质"],
                  hint:"只改变画质档位，不改变渲染比例")
            rule("显示分辨率",1.65)
            group(GameOptions.resolutionNames,2.13,240,settings.resolution,
                  hint:"改变内部渲染分辨率")
            label("画质只改变光影档位；渲染比例单独选择，选「流畅」不会自动开启「自动调节」。",x+36,y+82+step*0.47+37,11,.mist)
            rule("渲染比例",3.3)
            if metalFX {
                group(RenderMode.allCases.map(\.shortLabel),3.79,250,settings.renderMode.rawValue,
                      ax:RenderMode.allCases.map(\.accessibilityLabel),
                      hint:"改变 MetalFX 渲染比例或开启自动调节")
            }else{label("当前设备仅支持原生分辨率",x+36,y+82+step*3.85,14)}
            actions([(settings.fullScreen ? UXCopy.fullscreenExit:UXCopy.fullscreenEnter,225,settings.fullScreen),
                     (statsOn ? UXCopy.hideFPS:UXCopy.showFPS,232,statsOn),
                     (resetArmed ? UXCopy.resetAllConfirm:UXCopy.resetAll,223,resetArmed)])
        case 4:
            tracks([[.speed,.sensitivity,.inertia],[.fov,.motion]],0.7)
            label("走到座位附近按 Z 坐下，按移动键即可起身。",x+36,y+95+3.95*step,13,.mist)
            actions([(settings.headBob ? "步行起伏已开启":"开启步行起伏",221,settings.headBob),
                     (state.seated ? "起身":"就近坐下",226,state.seated),
                     (state.touring ? "结束自动漫步":"自动漫步",82,state.touring)])
        case 5:
            tracks([[.master,.rainfall,.ocean,.gusts],[.room,.steps,.thunder]],0.6)
            label(audioUnavailable ? "音频设备不可用 · 请检查输出设备" : (settings.muted ? "环境声已静音":"环境声已开启"),
                  x+36,y+height-96,13,audioUnavailable ? .ember:.mist,.medium)
            actions([(settings.muted ? "取消静音":"静音",222,settings.muted),("重置混音",233,false)])
        case 6:
            rule("无损 PNG  ·  保存到「图片 / 岬雨」",0)
            tracks([[.exposure,.fov],[.hour,.rain]],0.6)
            rule("每张照片的累积采样",3)
            group(["8 次","16 次","32 次","64 次"],3.52,260,[8,16,32,64].firstIndex(of:settings.photoSamples) ?? 1,
                  hint:"每张照片累积的采样次数")
            label(UXCopy.photoNote,x+36,y+82+step*4.12,11,.mist)
            label(UXCopy.photoMemoryPrefix+"；渲染中按 Esc 或 P 取消。",x+36,y+82+step*4.38,11,.mist)
            actions([(settings.photoLabel+"  切换尺寸",229,false),
                     (frozen ? UXCopy.resumeWorld:UXCopy.pauseWorld,227,frozen),
                     ("P  拍摄",228,false),("V  封面竖屏",84,false),("隐藏界面",230,false)])
            axNote("P："+UXCopy.photoBanner+"；V："+UXCopy.photoCover,x+36,y+82+step*4.12,width-72)
            axNote(UXCopy.hideInterfaceHelp,x+36,y+height-72,width-72)
        case 7:
            let lines=[("W A S D   /   方向键","移动；按住 Shift 加快脚步"),
              ("移动鼠标   /   滚轮","环顾与变焦；Esc 释放鼠标"),
              ("1 – 9   /   Q  E","直达地点或切换到相邻地点"),
              ("X   /   I","切换超分模式、显示实际呈现帧率与分辨率"),
              ("单击水面   /   Z","在画面中心激起涟漪；就近坐下或起身"),
              ("B   /   M","切换步行起伏与环境声"),
              ("T   /   R   /   G","自动漫步（先回 5 号点）、回露台、去健身房"),
              ("F   /   H","全屏；隐藏或恢复全部界面（标题/提示/帧率/按钮）"),
              ("P   /   V","拍摄当前取景；封面竖屏壁纸（固定机位）"),
              ("空格   /   Tab",UXCopy.spaceHelp),
              ("菜单内键盘","Tab/方向键选择，回车或空格激活，←→调滑块，Esc 返回"),
              ("菜单栏快捷键",UXCopy.menuShortcuts)]
            let rows=max(1,(lines.count+1)/2)
            let rowStep=(height-102)/CGFloat(rows)
            let colW=(width-43)/2-24
            for (i,pair) in lines.enumerated(){
                let row=CGFloat(i%rows),col=CGFloat(i/rows)
                let l=x+37+col*(width-43)/2
                let y0=y+87+rowStep*row
                label(pair.0,l,y0,13.5,.ember,.medium)
                // Descriptions wrap inside their column (the pause row is longer
                // than one line at the minimum window width).
                textBlock(pair.1,l,y0+21,colW,NSFont.systemFont(ofSize:12.5),.linen,
                          maxHeight:max(18,rowStep-27))
                axText(pair.0+"："+pair.1,NSRect(x:l,y:y0,width:colW,height:max(20,rowStep-22)))
            }
        default:break
        }
        // Keyboard affordance line inside the panel; a menu toast uses the
        // bottom margin so it never hides the actions row.
        if mode != 7 || h>=560 {
            label("Tab / 方向键 选择   ·   回车 / 空格 激活   ·   ← → 调滑块   ·   Esc 返回",
                  cx,y+height-15,9.5,.mist,track:0.3,center:true)
        }
        if messageUntil>now && !hint.isEmpty {
            if h>=584 {drawToast(hint,h-46,w,cx,34)}
            else {drawToast(hint,h-26,w,cx,23)}
        }
    }
}
