import Foundation

/// Positions et heures du Soleil et de la Lune (formules de « Astronomical Algorithms », J. Meeus,
/// simplifiées comme dans la bibliothèque SunCalc). Précision : quelques minutes sur les heures.
enum Astro {
    private static let rad = Double.pi / 180
    private static let e = rad * 23.4397          // obliquité de l'écliptique
    private static let J1970 = 2440588.0, J2000 = 2451545.0

    static func toDays(_ d: Date) -> Double { d.timeIntervalSince1970 / 86400 - 0.5 + J1970 - J2000 }
    private static func fromJulian(_ j: Double) -> Date { Date(timeIntervalSince1970: (j + 0.5 - J1970) * 86400) }

    private static func rightAscension(_ l: Double, _ b: Double) -> Double { atan2(sin(l) * cos(e) - tan(b) * sin(e), cos(l)) }
    private static func declination(_ l: Double, _ b: Double) -> Double { asin(sin(b) * cos(e) + cos(b) * sin(e) * sin(l)) }
    private static func azimuth(_ H: Double, _ phi: Double, _ dec: Double) -> Double { atan2(sin(H), cos(H) * sin(phi) - tan(dec) * cos(phi)) }
    private static func altitude(_ H: Double, _ phi: Double, _ dec: Double) -> Double { asin(sin(phi) * sin(dec) + cos(phi) * cos(dec) * cos(H)) }
    private static func siderealTime(_ d: Double, _ lw: Double) -> Double { rad * (280.16 + 360.9856235 * d) - lw }

    private static func refraction(_ h0: Double) -> Double {
        let h = max(h0, 0)
        return 0.0002967 / tan(h + 0.00312536 / (h + 0.08901179))
    }

    // MARK: Soleil

    private static func solarMeanAnomaly(_ d: Double) -> Double { rad * (357.5291 + 0.98560028 * d) }

    private static func eclipticLongitude(_ M: Double) -> Double {
        let C = rad * (1.9148 * sin(M) + 0.02 * sin(2 * M) + 0.0003 * sin(3 * M))
        return M + C + rad * 102.9372 + .pi
    }

    private static func sunCoords(_ d: Double) -> (dec: Double, ra: Double) {
        let L = eclipticLongitude(solarMeanAnomaly(d))
        return (declination(L, 0), rightAscension(L, 0))
    }

    /// Altitude et azimut du Soleil, en degrés (azimut compté depuis le nord, vers l'est).
    static func sun(_ date: Date, lat: Double, lon: Double) -> (alt: Double, az: Double) {
        let lw = rad * -lon, phi = rad * lat, d = toDays(date)
        let c = sunCoords(d)
        let H = siderealTime(d, lw) - c.ra
        return (altitude(H, phi, c.dec) / rad, (azimuth(H, phi, c.dec) / rad + 180).truncatingRemainder(dividingBy: 360))
    }

    struct SunTimes {
        var sunrise: Date?, sunset: Date?
        var nightEnd: Date?, night: Date?          // nuit astronomique (Soleil à -18°)
        var nauticalDawn: Date?, nauticalDusk: Date?
        var dawn: Date?, dusk: Date?               // crépuscule civil
    }

    /// Heures du Soleil pour le jour (midi solaire le plus proche de `date`).
    static func sunTimes(_ date: Date, lat: Double, lon: Double) -> SunTimes {
        let lw = rad * -lon, phi = rad * lat, J0 = 0.0009
        let d = toDays(date)
        let n = (d - J0 - lw / (2 * .pi)).rounded()
        let ds = J0 + lw / (2 * .pi) + n
        let M = solarMeanAnomaly(ds), L = eclipticLongitude(M), dec = declination(L, 0)
        let Jnoon = J2000 + ds + 0.0053 * sin(M) - 0.0069 * sin(2 * L)

        func pair(_ h0: Double) -> (Date?, Date?) {
            let x = (sin(h0 * rad) - sin(phi) * sin(dec)) / (cos(phi) * cos(dec))
            guard x >= -1, x <= 1 else { return (nil, nil) }   // jour ou nuit polaire
            let w = acos(x)
            let a = J0 + (w + lw) / (2 * .pi) + n
            let Jset = J2000 + a + 0.0053 * sin(M) - 0.0069 * sin(2 * L)
            return (fromJulian(Jnoon - (Jset - Jnoon)), fromJulian(Jset))
        }
        var t = SunTimes()
        (t.sunrise, t.sunset) = pair(-0.833)
        (t.dawn, t.dusk) = pair(-6)
        (t.nauticalDawn, t.nauticalDusk) = pair(-12)
        (t.nightEnd, t.night) = pair(-18)
        return t
    }

    // MARK: Lune

    private static func moonCoords(_ d: Double) -> (ra: Double, dec: Double, dist: Double) {
        let L = rad * (218.316 + 13.176396 * d)
        let M = rad * (134.963 + 13.064993 * d)
        let F = rad * (93.272 + 13.229350 * d)
        let l = L + rad * 6.289 * sin(M)
        let b = rad * 5.128 * sin(F)
        let dt = 385001 - 20905 * cos(M)
        return (rightAscension(l, b), declination(l, b), dt)
    }

    struct MoonPosition {
        let alt: Double, az: Double          // degrés
        let distance: Double                 // km
        let parallacticAngle: Double         // radians
    }

    static func moon(_ date: Date, lat: Double, lon: Double) -> MoonPosition {
        let lw = rad * -lon, phi = rad * lat, d = toDays(date)
        let c = moonCoords(d)
        let H = siderealTime(d, lw) - c.ra
        var h = altitude(H, phi, c.dec)
        let pa = atan2(sin(H), tan(phi) * cos(c.dec) - sin(c.dec) * cos(H))
        h += refraction(h)
        return MoonPosition(alt: h / rad, az: (azimuth(H, phi, c.dec) / rad + 180).truncatingRemainder(dividingBy: 360),
                            distance: c.dist, parallacticAngle: pa)
    }

    struct Illumination {
        let fraction: Double     // 0 nouvelle lune … 1 pleine lune
        let phase: Double        // 0 nouvelle, 0,25 premier quartier, 0,5 pleine, 0,75 dernier quartier
        let angle: Double        // angle de position du milieu du limbe éclairé (radians, depuis le nord vers l'est)
    }

    static func illumination(_ date: Date) -> Illumination {
        let d = toDays(date)
        let s = sunCoords(d), m = moonCoords(d)
        let sdist = 149598000.0
        let phi = acos(sin(s.dec) * sin(m.dec) + cos(s.dec) * cos(m.dec) * cos(s.ra - m.ra))
        let inc = atan2(sdist * sin(phi), m.dist - sdist * cos(phi))
        let angle = atan2(cos(s.dec) * sin(s.ra - m.ra),
                          sin(s.dec) * cos(m.dec) - cos(s.dec) * sin(m.dec) * cos(s.ra - m.ra))
        return Illumination(fraction: (1 + cos(inc)) / 2,
                            phase: 0.5 + 0.5 * inc * (angle < 0 ? -1 : 1) / .pi,
                            angle: angle)
    }

    /// Lever et coucher de la Lune entre `start` et `start` + 24 h (interpolation quadratique heure par heure).
    static func moonTimes(from start: Date, lat: Double, lon: Double) -> (rise: Date?, set: Date?) {
        let hc = 0.133   // degrés : demi-diamètre et parallaxe
        func h(_ hours: Double) -> Double { moon(start.addingTimeInterval(hours * 3600), lat: lat, lon: lon).alt - hc }
        var rise: Double?, set: Double?
        var h0 = h(0)
        var i = 1.0
        while i <= 23 {
            let h1 = h(i), h2 = h(i + 1)
            let a = (h0 + h2) / 2 - h1, b = (h2 - h0) / 2
            let xe = -b / (2 * a), ye = (a * xe + b) * xe + h1
            let disc = b * b - 4 * a * h1
            var roots = 0, x1 = 0.0, x2 = 0.0
            if disc >= 0, a != 0 {
                let dx = sqrt(disc) / (abs(a) * 2)
                x1 = xe - dx; x2 = xe + dx
                if abs(x1) <= 1 { roots += 1 }
                if abs(x2) <= 1 { roots += 1 }
                if x1 < -1 { x1 = x2 }
            }
            if roots == 1 {
                if h0 < 0 { rise = rise ?? i + x1 } else { set = set ?? i + x1 }
            } else if roots == 2 {
                rise = rise ?? i + (ye < 0 ? x2 : x1)
                set = set ?? i + (ye < 0 ? x1 : x2)
            }
            if rise != nil && set != nil { break }
            h0 = h2
            i += 2
        }
        return (rise.map { start.addingTimeInterval($0 * 3600) }, set.map { start.addingTimeInterval($0 * 3600) })
    }

    // MARK: Phases

    enum PhaseKind: Int, CaseIterable {
        case new = 0, firstQuarter, full, lastQuarter
        var target: Double { Double(rawValue) * 0.25 }
        var name: String {
            switch self {
            case .new: return "Nouvelle lune"
            case .firstQuarter: return "Premier quartier"
            case .full: return "Pleine lune"
            case .lastQuarter: return "Dernier quartier"
            }
        }
    }

    /// Prochaines phases principales après `date`, à l'heure près.
    static func nextPhases(after date: Date, count: Int = 4) -> [(PhaseKind, Date)] {
        var out: [(PhaseKind, Date)] = []
        // Écart signé de phase, ramené dans [-0,5 ; 0,5).
        func diff(_ t: Date, _ k: PhaseKind) -> Double {
            var x = illumination(t).phase - k.target
            x -= (x + 0.5).rounded(.down)
            return x
        }
        var t = date
        let step: TimeInterval = 6 * 3600
        while out.count < count, t < date.addingTimeInterval(40 * 86400) {
            let t2 = t.addingTimeInterval(step)
            for k in PhaseKind.allCases {
                let a = diff(t, k), b = diff(t2, k)
                if a < 0, b >= 0, b - a < 0.25 {
                    var lo = t, hi = t2
                    for _ in 0..<12 {
                        let mid = lo.addingTimeInterval(hi.timeIntervalSince(lo) / 2)
                        if diff(mid, k) < 0 { lo = mid } else { hi = mid }
                    }
                    out.append((k, hi))
                }
            }
            t = t2
        }
        return Array(out.sorted { $0.1 < $1.1 }.prefix(count))
    }

    /// Nom de la phase en français, à partir de la phase 0…1.
    static func phaseName(_ p: Double) -> String {
        switch p {
        case ..<0.02, 0.98...: return "Nouvelle lune"
        case ..<0.23: return "Premier croissant"
        case ..<0.27: return "Premier quartier"
        case ..<0.48: return "Gibbeuse croissante"
        case ..<0.52: return "Pleine lune"
        case ..<0.73: return "Gibbeuse décroissante"
        case ..<0.77: return "Dernier quartier"
        default: return "Dernier croissant"
        }
    }

    /// Âge de la lune en jours depuis la nouvelle lune.
    static func age(_ phase: Double) -> Double { phase * 29.530588 }
}
