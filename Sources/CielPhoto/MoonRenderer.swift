import Foundation
import CoreGraphics
import AppKit

/// Image de la Lune calculée pixel par pixel : carte d'albédo procédurale (mers lunaires à leur place réelle,
/// cratères rayonnants, petits cratères), éclairage selon la phase, lumière cendrée, orientation vue du lieu.
enum MoonRenderer {
    /// Carte d'albédo en projection équirectangulaire (face visible : longitudes -90…+90).
    private static let texW = 512, texH = 256
    private static let albedo: [Float] = buildAlbedo()

    private struct Spot { let lat: Double; let lon: Double; let r: Double; let k: Double }

    /// Mers lunaires (latitude, longitude sélénographiques en degrés, rayon angulaire, assombrissement).
    private static let maria: [Spot] = [
        // Océan des Tempêtes (forme irrégulière : plusieurs taches)
        Spot(lat: 12, lon: -55, r: 13, k: 0.40), Spot(lat: 26, lon: -52, r: 12, k: 0.40),
        Spot(lat: 0, lon: -58, r: 10, k: 0.38), Spot(lat: 38, lon: -60, r: 8, k: 0.36),
        Spot(lat: -6, lon: -44, r: 8, k: 0.36), Spot(lat: 7, lon: -32, r: 7, k: 0.34),
        Spot(lat: 33, lon: -16, r: 17, k: 0.44),   // mer des Pluies
        Spot(lat: 28, lon: 17, r: 10.5, k: 0.42),  // mer de la Sérénité
        Spot(lat: 8.5, lon: 31, r: 11, k: 0.45),   // mer de la Tranquillité
        Spot(lat: 17, lon: 59, r: 7, k: 0.44),     // mer des Crises
        Spot(lat: -8, lon: 51, r: 9, k: 0.38),     // mer de la Fécondité
        Spot(lat: -15, lon: 35, r: 5, k: 0.38),    // mer du Nectar
        Spot(lat: -21, lon: -17, r: 10, k: 0.34),  // mer des Nuées
        Spot(lat: -24, lon: -39, r: 5, k: 0.40),   // mer des Humeurs
        Spot(lat: -10, lon: -23, r: 5, k: 0.32),   // mer de la Connaissance
        Spot(lat: 13, lon: 4, r: 4, k: 0.34),      // mer des Vapeurs
        Spot(lat: 57, lon: -25, r: 5, k: 0.32), Spot(lat: 57, lon: -5, r: 5, k: 0.32),
        Spot(lat: 56, lon: 15, r: 5, k: 0.30),     // mer du Froid
        Spot(lat: -40, lon: 8, r: 4, k: 0.18),
    ]

    /// Cratères jeunes et brillants, avec rayons d'éjecta pour Tycho et Copernic.
    private static let bright: [(lat: Double, lon: Double, r: Double, rays: Double)] = [
        (-43.3, -11.2, 1.6, 1.0),   // Tycho
        (9.6, -20.1, 1.5, 0.6),     // Copernic
        (8.1, -38.0, 0.9, 0.45),    // Kepler
        (23.7, -47.4, 0.8, 0.3),    // Aristarque
        (-8.9, 61.1, 0.7, 0.2),     // Langrenus
    ]

    private static func hash(_ x: Int, _ y: Int) -> Double {
        var h = UInt64(bitPattern: Int64(x &* 374761393 &+ y &* 668265263))
        h = (h ^ (h >> 13)) &* 1274126177
        return Double((h ^ (h >> 16)) & 0xFFFF) / 65535
    }

    /// Bruit de valeur lissé (coordonnées en cellules).
    private static func noise(_ x: Double, _ y: Double) -> Double {
        let xi = Int(floor(x)), yi = Int(floor(y))
        let fx = x - floor(x), fy = y - floor(y)
        let sx = fx * fx * (3 - 2 * fx), sy = fy * fy * (3 - 2 * fy)
        let a = hash(xi, yi), b = hash(xi + 1, yi), c = hash(xi, yi + 1), d = hash(xi + 1, yi + 1)
        return (a + (b - a) * sx) + ((c + (d - c) * sx) - (a + (b - a) * sx)) * sy
    }

    private static func angularDistance(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
        let r = Double.pi / 180
        let c = sin(lat1 * r) * sin(lat2 * r) + cos(lat1 * r) * cos(lat2 * r) * cos((lon1 - lon2) * r)
        return acos(max(-1, min(1, c))) / r
    }

    private static func buildAlbedo() -> [Float] {
        var tex = [Float](repeating: 0, count: texW * texH)
        // Petits cratères : positions pseudo-aléatoires fixes.
        var craters: [(lat: Double, lon: Double, r: Double)] = []
        for i in 0..<420 {
            let u = hash(i, 17), v = hash(i, 91), w = hash(i, 53)
            craters.append((asin(2 * u - 1) * 180 / .pi, v * 180 - 90, 0.4 + 2.6 * w * w))
        }
        for j in 0..<texH {
            let lat = 90 - (Double(j) + 0.5) * 180 / Double(texH)
            for i in 0..<texW {
                let lon = -90 + (Double(i) + 0.5) * 180 / Double(texW)
                // Hautes terres claires et granuleuses.
                var a = 0.80 + 0.10 * (noise(lon / 4, lat / 4) - 0.5) + 0.06 * (noise(lon / 1.3, lat / 1.3) - 0.5)
                // Mers : bords adoucis et irréguliers.
                var dark = 0.0
                for m in maria where abs(lat - m.lat) < m.r * 1.6 {
                    let d = angularDistance(lat, lon, m.lat, m.lon)
                    let edge = m.r * (0.85 + 0.3 * noise(lon / 3 + m.lon, lat / 3 + m.lat))
                    if d < edge * 1.3 {
                        let t = max(0, min(1, (edge * 1.3 - d) / (edge * 0.5)))
                        dark = max(dark, m.k * t * t * (3 - 2 * t))
                    }
                }
                a -= dark * (0.9 + 0.2 * noise(lon / 2, lat / 2))
                // Petits cratères : cuvette sombre et rebord clair.
                for c in craters where abs(lat - c.lat) < c.r * 1.3 {
                    let d = angularDistance(lat, lon, c.lat, c.lon)
                    if d < c.r * 1.3 {
                        let x = d / c.r
                        a += x < 0.8 ? -0.05 : (x < 1.05 ? 0.07 : 0)
                    }
                }
                // Cratères brillants et rayons.
                for b in bright {
                    let d = angularDistance(lat, lon, b.lat, b.lon)
                    if d < b.r { a = max(a, 0.98) }
                    if b.rays > 0, d < 40 * b.rays {
                        let bearing = atan2(lon - b.lon, lat - b.lat)
                        let ray = pow(max(0, sin(bearing * 9 + b.lat) * sin(bearing * 5 + b.lon)), 6)
                        a += 0.22 * b.rays * ray * max(0, 1 - d / (40 * b.rays)) * (1 - dark)
                        a += 0.10 * b.rays * max(0, 1 - d / (6 * b.r + 3))
                    }
                }
                tex[j * texW + i] = Float(max(0.08, min(1, a)))
            }
        }
        return tex
    }

    /// Rend la Lune en `size` × `size` pixels.
    /// - fraction, limbAngle : éclairage (Astro.illumination) ; rotation : angle de l'image (parallactique) en radians.
    static func image(size: Int, fraction: Double, limbAngle: Double, rotation: Double = 0, earthshine: Bool = true) -> CGImage? {
        let n = size
        var px = [UInt8](repeating: 0, count: n * n * 4)
        // Direction du Soleil vue de la Lune, repère : x vers la droite (ouest du ciel), y vers le haut (nord), z vers nous.
        let cosI = max(-1, min(1, 2 * fraction - 1))
        let sinI = sqrt(max(0, 1 - cosI * cosI))
        let lx = -sin(limbAngle) * sinI, ly = cos(limbAngle) * sinI, lz = cosI
        let cr = cos(rotation), sr = sin(rotation)
        let shine = earthshine ? 0.035 * (1 - fraction) : 0
        let half = Double(n) / 2, radius = half - 1

        albedo.withUnsafeBufferPointer { tex in
            for j in 0..<n {
                for i in 0..<n {
                    // Coordonnées dans le repère de l'image (y vers le haut), puis repère nord en haut.
                    let xs = (Double(i) + 0.5 - half) / radius, ys = (half - Double(j) - 0.5) / radius
                    let r2 = xs * xs + ys * ys
                    if r2 > 1.02 { continue }
                    let x = xs * cr - ys * sr, y = xs * sr + ys * cr
                    let z = sqrt(max(0, 1 - min(1, r2)))
                    // Lat / lon sélénographiques (est sélénographique à droite de l'image nord en haut).
                    let lat = asin(max(-1, min(1, y))) * 180 / .pi
                    let lon = atan2(x, z) * 180 / .pi
                    let ti = min(texW - 1, max(0, Int((lon + 90) / 180 * Double(texW))))
                    let tj = min(texH - 1, max(0, Int((90 - lat) / 180 * Double(texH))))
                    let alb = Double(tex[tj * texW + ti])
                    // Loi de Lommel-Seeliger : disque éclairé presque uniforme, terminateur net.
                    let mu0 = x * lx + y * ly + z * lz
                    var lum = mu0 > 0 ? 2.1 * mu0 / (mu0 + z + 0.05) : 0
                    lum = lum * alb + shine * alb
                    let edge = r2 > 1 ? max(0, 1 - (r2 - 1) * 50) : 1   // anticrénelage du bord
                    let v = min(1, lum) * edge
                    let k = (j * n + i) * 4
                    px[k] = UInt8(min(255, v * 248))        // R (teinte légèrement chaude)
                    px[k + 1] = UInt8(min(255, v * 242))    // G
                    px[k + 2] = UInt8(min(255, v * 228))    // B
                    px[k + 3] = UInt8(min(255, edge * 255 * (lum > 0.001 ? 1 : 0.0)))
                }
            }
        }
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let provider = CGDataProvider(data: Data(px) as CFData) else { return nil }
        return CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: n * 4, space: cs,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// Préchauffe la texture (à appeler hors du fil principal au démarrage).
    static func warmUp() { _ = albedo.count }
}
