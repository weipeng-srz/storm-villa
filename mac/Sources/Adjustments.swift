import Foundation

// The same range drives pointer input, knob position and the value label.
// All distances are metres, times are local solar hours and angles are degrees.
enum Adjustment:Int,CaseIterable {
    case hour=300, rain, wind, windAngle, clouds, swell, mist, lightningRate, daylight, lamplight
    case master, ocean, rainfall, gusts, room, steps, thunder
    case speed, sensitivity, fov, motion, inertia, exposure

    typealias Control=(name:String, path:WritableKeyPath<GameOptions,Float>, span:ClosedRange<Float>)
    var control:Control {
        switch self {
        case .hour:          return ("时间",\.hour,0...24)
        case .rain:          return ("雨量",\.rain,0...1.5)
        case .wind:          return ("风力",\.wind,0...1.5)
        case .windAngle:     return ("风向",\.windAngle,-180...180)
        case .clouds:        return ("云量",\.clouds,0...1)
        case .swell:         return ("海浪",\.swell,0...2)
        case .mist:          return ("海雾",\.mist,0...2)
        case .lightningRate: return ("雷暴频率",\.lightningRate,0...2)
        case .daylight:      return ("天光",\.daylight,0.025...1.5)
        case .lamplight:     return ("室内灯光",\.lamplight,0...1.5)
        case .master:        return ("总音量",\.volume,0...1)
        case .ocean:         return ("海浪",\.oceanVolume,0...1.5)
        case .rainfall:      return ("降雨",\.rainVolume,0...1.5)
        case .gusts:         return ("海风",\.windVolume,0...1.5)
        case .room:          return ("室内环境",\.roomVolume,0...1.5)
        case .steps:         return ("脚步",\.stepVolume,0...1.5)
        case .thunder:       return ("雷声",\.thunderVolume,0...1.5)
        case .speed:         return ("步行速度",\.speed,0.5...3)
        case .sensitivity:   return ("鼠标速度",\.sensitivity,0.15...3)
        case .fov:           return ("垂直视角",\.fov,35...82)
        case .motion:        return ("步态幅度",\.motion,0...2)
        case .inertia:       return ("镜头惯性",\.inertia,0...1)
        case .exposure:      return ("曝光",\.exposure,0.16...2.4)
        }
    }
    func apply(_ position:Float,to settings:inout GameOptions){
        let (_,path,range)=control
        var value=range.lowerBound+min(1,max(0,position))*(range.upperBound-range.lowerBound)
        if self == .hour {value=(value*12).rounded()/12}
        if self == .windAngle {value=value.rounded()}
        settings[keyPath:path]=min(range.upperBound,max(range.lowerBound,value))
        if self == .master {settings.muted=false}
        if self == .lightningRate {settings.lightning=value>0}
        if self == .motion {settings.headBob=value>0}
    }
    func read(_ settings:GameOptions)->(CGFloat,String){
        let (_,path,range)=control
        let v=settings[keyPath:path]
        let progress=CGFloat(min(1,max(0,(v-range.lowerBound)/(range.upperBound-range.lowerBound))))
        let display:String
        switch self {
        case .hour:
            let minutes=Int((v*60).rounded())%1440
            display=String(format:"%02d:%02d",minutes/60,minutes%60)
        case .speed:display=String(format:"%.1f m/s",v)
        case .windAngle,.fov:display=String(format:"%.0f°",v)
        case .lightningRate:display=settings.lightning ? String(format:"%.1f×",v):"关闭"
        case .exposure:display=String(format:"%+.1f EV",log2(v))
        default:display=String(format:"%.0f%%",v*100)
        }
        return (progress,display)
    }
}
