import Foundation
import CoreGraphics

/// The light over the pond at a given local time: where shadows fall, and how dark or warm the water looks.
/// Uses fixed sunrise and sunset times rather than the device's location (which would need permission);
/// the sun is in the south at noon, or the north for regions in the southern hemisphere.
struct Sky {
    static let sunrise = 6.5, sunset = 19.5        // local hours
    private static let maxSunElevation: CGFloat = 60 * .pi / 180

    /// The light that casts the fish's shadow: the sun by day, the moon at night.
    struct Light {
        var azimuth: CGFloat      // screen direction towards the light, radians (up is north)
        var elevation: CGFloat    // radians above the horizon
        var strength: CGFloat     // 0...1, scales the shadow's darkness
    }

    let light: Light
    let night: CGFloat            // 0 in daylight ... 1 once twilight is over
    let warmth: CGFloat           // 0...1 glow around sunrise and sunset
    let sunAzimuth: CGFloat       // screen direction towards the sun, also while it is just below the horizon
    let moonlight: CGFloat        // 0 new moon ... 1 full moon

    init(hour: Double, date: Date, southern: Bool = Sky.isSouthernHemisphere) {
        let dayHours = Sky.sunset - Sky.sunrise
        let side: CGFloat = southern ? 1 : -1      // which way the arc bends at noon
        let sunElevation: CGFloat
        let moon = Sky.moonIllumination(at: date)
        moonlight = moon

        if hour >= Sky.sunrise && hour < Sky.sunset {
            let s = CGFloat((hour - Sky.sunrise) / dayHours)          // 0 sunrise ... 1 sunset
            sunElevation = sin(.pi * s) * Sky.maxSunElevation
            sunAzimuth = side * .pi * s
            light = Light(azimuth: sunAzimuth, elevation: sunElevation, strength: 1)
        } else {
            let n = CGFloat((hour - Sky.sunset + 24).truncatingRemainder(dividingBy: 24) / (24 - dayHours))
            sunElevation = -sin(.pi * n) * 0.5
            sunAzimuth = n < 0.5 ? side * .pi : 0                       // set in the west, rises in the east
            // The moon takes the same path across the night sky, lower and dimmer.
            light = Light(azimuth: side * .pi * n, elevation: sin(.pi * n) * Sky.maxSunElevation * 0.8,
                          strength: 0.7 * moon)
        }

        // Twilight: fully dark once the sun is about 9° below the horizon.
        night = Sky.smoothstep(0.05, -0.15, sunElevation)
        warmth = max(0, 1 - abs(sunElevation - 0.02) / 0.22)
    }

    /// Local time of day in hours.
    static func hour(of date: Date, calendar: Calendar = .current) -> Double {
        let c = calendar.dateComponents([.hour, .minute, .second], from: date)
        return Double(c.hour ?? 12) + Double(c.minute ?? 0) / 60 + Double(c.second ?? 0) / 3600
    }

    /// Fraction of the moon that is lit, from its age since a known new moon (6 Jan 2000, 18:14 UTC).
    static func moonIllumination(at date: Date) -> CGFloat {
        let synodicMonth = 29.530588853
        let days = (date.timeIntervalSince1970 - 947_182_440) / 86_400
        let age = (days.truncatingRemainder(dividingBy: synodicMonth) + synodicMonth)
            .truncatingRemainder(dividingBy: synodicMonth)
        return CGFloat((1 - cos(2 * .pi * age / synodicMonth)) / 2)
    }

    static let isSouthernHemisphere: Bool = {
        let southern: Set<String> = ["AU", "NZ", "AR", "CL", "UY", "PY", "BO", "PE", "BR", "ZA", "NA", "BW",
                                     "ZW", "MZ", "MG", "LS", "SZ", "FJ", "NC", "PF", "WS", "TO"]
        return southern.contains((Locale.current as NSLocale).countryCode ?? "")
    }()

    /// 0 at `edge0`, 1 at `edge1`, smooth in between (either order).
    private static func smoothstep(_ edge0: CGFloat, _ edge1: CGFloat, _ x: CGFloat) -> CGFloat {
        let t = min(1, max(0, (x - edge0) / (edge1 - edge0)))
        return t * t * (3 - 2 * t)
    }
}
