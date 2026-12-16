import Foundation

// Anchors are on the upholstery, in estate metres, after the small prop
// offsets in Lived*.js and Kitchen.js. The aisle is a standing spot on the
// open side of the furniture. Only the short final sit crosses its footprint.
struct RestSeat {
    let place: Int
    let cushion, aisle: SIMD2<Double>
    let height, yaw: Double

    init(_ place: Int, _ x: Double, _ z: Double, _ height: Double,
         _ yaw: Double, _ aisleX: Double, _ aisleZ: Double) {
        self.place = place
        cushion = SIMD2(x, z)
        self.height = height
        self.yaw = yaw
        aisle = SIMD2(aisleX, aisleZ)
    }

    static let seats: [RestSeat] = [
        // Rain lounge, reading chair and the chair pulled back from dinner.
        .init(5, 4.56, 22.83, 0.479, 0.16, 5.43, 23.17),
        .init(5, 1.30, 20.86, 0.458, -2.43, 2.20, 20.97),
        .init(5, 8.728, 22.785, 0.499, -0.192, 8.065, 22.77),
        // Court sofa and chairs. The opposite barrel chair holds a bag.
        .init(6, 12.58, -13.853, 0.498, .pi, 12.58, -13.24),
        .init(6, 14.69, -12.61, 0.486, 0.95, 14.99, -13.46),
        .init(6, 9.054, -17.956, 0.486, -1.849, 9.23, -17.06),
        // Reading pair and low tasting table.
        .init(7, 2.22, -13.45, 0.473, -2.723, 2.49, -12.66),
        .init(7, 4.465, -13.58, 0.473, 2.71, 4.17, -12.80),
        .init(7, 1.936, -18.11, 0.486, -1.615, 1.98, -16.99),
        .init(7, 4.31, -18.11, 0.486, 1.613, 4.25, -16.99),
        // Sea suite daybed, island stools, dining chairs and library.
        .init(8, 8.877, -13.59, 0.498, .pi, 8.88, -12.78),
        .init(9, 19.51, -8.727, 0.697, 1.728, 20.12, -8.73),
        .init(9, 19.49, -7.967, 0.697, 1.489, 20.12, -7.97),
        .init(9, 19.512, -6.902, 0.697, 1.366, 20.12, -6.90),
        .init(10, 19.404, -1.136, 0.505, 1.714, 20.10, -1.13),
        .init(10, 19.442, -0.195, 0.505, 1.363, 20.10, -0.19),
        .init(10, 19.375, 0.937, 0.505, 1.656, 20.10, 0.94),
        .init(11, 17.13, 5.545, 0.448, -2.711, 17.91, 6.16),
        .init(11, 17.16, 8.46, 0.448, -0.401, 17.93, 7.825),
        .init(11, 20.12, 9.273, 0.503, 1.502, 20.12, 8.59),
        // Shower bench, dressing bench, screening room, guest suite,
        // studio stool and the clear end of the gym window bench.
        .init(12, 17.05, 11.59, 0.531, .pi, 17.05, 12.95),
        .init(13, 16.73, -7.965, 0.509, -.pi / 2, 17.50, -7.965),
        .init(14, 19.32, -0.96, 0.482, .pi, 20.19, -0.82),
        .init(15, 17.98, 6.76, 0.491, .pi, 17.98, 7.5),
        .init(15, 16.80, 9.24, 0.457, -0.777, 17.49, 8.46),
        .init(15, 18.66, 9.60, 0.473, 0, 18.66, 9.07),
        .init(16, 17.723, 13.362, 0.624, .pi / 2, 18.49, 13.36),
        .init(19, 17.99, 25.56, 0.497, 0, 17.99, 24.84)
    ]
}

// Time-parametrised in both directions, so getting up midway retraces
// precisely the same clear floor. A look gesture takes over from the
// initial turn. Rising never rotates the view back against the user's input.
struct Rest {
    private let origin, destination: SIMD3<Double>
    private let aisle: SIMD2<Double>
    private let approach, duration, turn, lift: Double
    private var time = 0.0
    private var align = true
    private var rising = false
    var returned: Bool { rising && time == 0 }

    init(_ seat: RestSeat, from origin: SIMD3<Double>, ground: Double, yaw: Double, pitch: Double) {
        self.origin = origin
        aisle = seat.aisle
        // The eyes are 74 cm above the compressed seat.
        destination = SIMD3(seat.cushion.x, ground + seat.height + 0.74, seat.cushion.y)
        turn = atan2(sin(seat.yaw - yaw), cos(seat.yaw - yaw))
        // If looking down at the cushion, bring the horizon back into
        // view. Preserve an already comfortable inclination.
        lift = min(0.07, max(-0.12, pitch)) - pitch
        approach = hypot(aisle.x - origin.x, aisle.y - origin.z)
        let reach = hypot(seat.cushion.x - aisle.x, seat.cushion.y - aisle.y)
        duration = max(approach + max(0.96, reach), abs(turn) * 0.55)
    }

    mutating func look() { align = false }
    mutating func rise() { rising = true; align = false }

    mutating func advance(_ dt: Double) -> (eye: SIMD3<Double>, yawDelta: Double, pitchDelta: Double) {
        if time == duration && !rising { return (destination, 0, 0) }
        func curve(_ x: Double) -> Double {
            let t = min(1, max(0, x))
            return t * t * (3 - 2 * t)
        }
        let previous = time
        time = min(duration, max(0, time + (rising ? -dt : dt)))
        let change = align ? curve(time / duration) - curve(previous / duration) : 0
        if time < approach {
            let start = SIMD2(origin.x, origin.z)
            let p = start + (aisle - start) * curve(time / approach)
            return (SIMD3(p.x, origin.y, p.y), turn * change, lift * change)
        }
        let progress = (time - approach) / (duration - approach)
        let end = SIMD2(destination.x, destination.z)
        let p = aisle + (end - aisle) * curve(progress)
        let y = origin.y + (destination.y - origin.y) * curve((progress - 0.16) / 0.84)
        return (SIMD3(p.x, y, p.y), turn * change, lift * change)
    }
}
