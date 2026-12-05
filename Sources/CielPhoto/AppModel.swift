import Foundation
import SwiftUI
import MapKit
import AppKit

enum MapLayer: String, CaseIterable, Identifiable {
    case satellite, forecast, score
    var id: String { rawValue }
    var label: String {
        switch self {
        case .satellite: return "Nuages (satellite)"
        case .forecast: return "Prévision"
        case .score: return "Indice photo"
        }
    }
}

struct Place: Equatable {
    var lat: Double
    var lon: Double
    var name: String
    static let plouaret = Place(lat: 48.6064, lon: -3.4670, name: "Plouaret-Trégor")
}

/// Créneau favorable pour photographier le ciel au lieu choisi.
struct PhotoWindow: Identifiable {
    let id = UUID()
    let start: Date, end: Date
    let score: Int
    let clear: Int
    let moonText: String
    var better: String?
}

struct MoonEvent { let date: Date; let azimuth: Double }

@MainActor
final class AppModel: ObservableObject {
    // Choix de l'utilisateur
    @Published var place = Place.plouaret {
        didSet { if oldValue.lat != place.lat || oldValue.lon != place.lon { placeChanged() } }
    }
    @Published var layer: MapLayer = MapLayer(rawValue: UserDefaults.standard.string(forKey: "layer") ?? "") ?? .satellite {
        didSet { UserDefaults.standard.set(layer.rawValue, forKey: "layer"); refreshGridImage() }
    }
    @Published var radarOn = UserDefaults.standard.bool(forKey: "radar") {
        didSet { UserDefaults.standard.set(radarOn, forKey: "radar") }
    }
    @Published var hourOffset = 0 { didSet { refreshGridImage() } }

    // Données affichées
    @Published private(set) var now = Date()
    @Published private(set) var moonImage: CGImage?
    @Published private(set) var illumination = Astro.illumination(Date())
    @Published private(set) var moonRise: MoonEvent?
    @Published private(set) var moonSet: MoonEvent?
    @Published private(set) var sun = Astro.SunTimes()
    @Published private(set) var night: (start: Date, end: Date)?
    @Published private(set) var moonUp: [(Date, Date)] = []
    @Published private(set) var nightScores: [(Date, Double)] = []
    @Published private(set) var phases: [(kind: Astro.PhaseKind, date: Date, image: CGImage?)] = []
    @Published private(set) var windows: [PhotoWindow] = []
    @Published private(set) var grid: CloudGrid?
    @Published private(set) var gridImage: CGImage?
    @Published private(set) var bestSpot: (lat: Double, lon: Double, score: Int)?
    @Published private(set) var satelliteVersion = 0
    @Published private(set) var radarPath: String?
    @Published private(set) var status: String?
    @Published private(set) var visible = true
    /// Faux après une minute de fenêtre masquée : la carte (MapKit, ~400 Mo) est alors détruite.
    @Published private(set) var mapAlive = true

    private var point: PointForecast?
    private(set) var region: MKCoordinateRegion?
    private var unloadTask: Task<Void, Never>?
    private var regionTask: Task<Void, Never>?
    private var placeTask: Task<Void, Never>?
    private var lastGridFetch = Date.distantPast
    private var lastSatellite = Date.distantPast
    private var lastForecast = Date.distantPast
    private var lastMoonRender = Date.distantPast
    private var started = false
    private var wake: CheckedContinuation<Void, Never>?
    private var wakeID = 0

    static let log = ProcessInfo.processInfo.environment["CIEL_LOG"] != nil
    static func debug(_ s: String) { FileHandle.standardError.write(Data("[CielPhoto] \(s)\n".utf8)) }

    init() {
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeOcclusionStateNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.visibilityChanged() }
        }
    }

    var selectedDate: Date {
        let h = Calendar.current.dateInterval(of: .hour, for: now)?.start ?? now
        return h.addingTimeInterval(Double(hourOffset) * 3600)
    }

    // MARK: - Boucle

    func run() async {
        guard !started else { return }
        started = true
        Task.detached(priority: .utility) { MoonRenderer.warmUp() }
        computeAstronomy()
        renderMoon()
        while !Task.isCancelled {
            if visible { await tick() }
            await sleep(60)
        }
    }

    private func sleep(_ seconds: Double) async {
        wakeID &+= 1
        let id = wakeID
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            wake = c
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(seconds), tolerance: .seconds(5))
                if self?.wakeID == id { self?.resume() }
            }
        }
    }

    private func resume() { wake?.resume(); wake = nil }

    private func visibilityChanged() {
        visible = NSApp.occlusionState.contains(.visible)
        unloadTask?.cancel()
        if visible {
            if !mapAlive { mapAlive = true }
            resume()
        } else {
            unloadTask = Task {
                try? await Task.sleep(for: .seconds(60))
                guard !Task.isCancelled, !visible else { return }
                mapAlive = false
            }
        }
    }

    /// Chaque minute (fenêtre visible) : astronomie ; tous les quarts d'heure : satellite et radar ; toutes les heures : prévisions.
    private func tick() async {
        now = Date()
        computeAstronomy()
        if now.timeIntervalSince(lastMoonRender) >= 600 { renderMoon() }
        if now.timeIntervalSince(lastSatellite) >= 900 {
            lastSatellite = now
            satelliteVersion += 1
            radarPath = await RadarOverlay.latestPath()
        }
        if now.timeIntervalSince(lastForecast) >= 3600 {
            await loadPointForecast()
            if let region { await loadGrid(for: region, force: true) }
        }
        refreshGridImage()
    }

    func refreshNow() {
        lastSatellite = .distantPast
        lastForecast = .distantPast
        resume()
    }

    // MARK: - Lieu et carte

    private func placeChanged() {
        computeAstronomy()
        renderMoon()
        placeTask?.cancel()
        placeTask = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            await loadPointForecast()
        }
    }

    func select(lat: Double, lon: Double) {
        place = Place(lat: lat, lon: lon, name: String(format: "%.3f° N, %.3f° %@", lat, abs(lon), lon < 0 ? "O" : "E"))
        let target = place
        CLGeocoder().reverseGeocodeLocation(CLLocation(latitude: lat, longitude: lon)) { [weak self] marks, _ in
            guard let m = marks?.first, let name = m.locality ?? m.name else { return }
            Task { @MainActor in
                guard let self, self.place.lat == target.lat, self.place.lon == target.lon else { return }
                self.place.name = name
            }
        }
    }

    func search(_ text: String) async {
        let req = MKLocalSearch.Request()
        req.naturalLanguageQuery = text
        if let region { req.region = region }
        guard let item = try? await MKLocalSearch(request: req).start().mapItems.first else {
            status = "Lieu introuvable : \(text)"
            return
        }
        status = nil
        let c = item.placemark.coordinate
        place = Place(lat: c.latitude, lon: c.longitude, name: item.name ?? text)
    }

    func regionChanged(_ r: MKCoordinateRegion) {
        region = r
        if layer == .score { refreshGridImage() }
        regionTask?.cancel()
        regionTask = Task {
            try? await Task.sleep(for: .milliseconds(1200))
            guard !Task.isCancelled else { return }
            await loadGrid(for: r, force: false)
        }
    }

    /// Charge une grille de prévision pour la zone visible si l'actuelle ne convient plus.
    private func loadGrid(for r: MKCoordinateRegion, force: Bool) async {
        let span = max(0.4, min(10, max(r.span.latitudeDelta, r.span.longitudeDelta / 1.5)))
        let latMin = r.center.latitude - span * 0.6, latMax = r.center.latitude + span * 0.6
        let lonSpan = max(0.6, min(15, r.span.longitudeDelta)) * 0.6
        let lonMin = r.center.longitude - lonSpan, lonMax = r.center.longitude + lonSpan
        if !force, let g = grid {
            let covered = g.lat0 <= r.center.latitude - r.span.latitudeDelta / 2 && g.latMax >= r.center.latitude + r.span.latitudeDelta / 2
                && g.lon0 <= r.center.longitude - r.span.longitudeDelta / 2 && g.lonMax >= r.center.longitude + r.span.longitudeDelta / 2
            let ratio = (g.latMax - g.lat0) / (latMax - latMin)
            if covered && ratio < 2.5 { return }
            
        }
        // Chaque point de la grille compte comme un appel Open-Meteo (limite de 600 par minute).
        if Date().timeIntervalSince(lastGridFetch) < 60 {
            if !force { gridRetry(for: r) }
            return
        }
        lastGridFetch = Date()
        do {
            let g = try await Weather.grid(latMin: latMin, latMax: latMax, lonMin: lonMin, lonMax: lonMax)
            grid = g
            lastForecast = Date()
            status = nil
            refreshGridImage()
            computeWindows()
        } catch {
            status = (error as NSError).code == 429 ? "Limite Open-Meteo, nouvel essai dans 1 min" : "Prévisions indisponibles"
            gridRetry(for: r)
        }
    }

    /// Nouvel essai après le délai minimal entre deux grilles, si la zone n'a pas changé entre-temps.
    private func gridRetry(for r: MKCoordinateRegion) {
        regionTask?.cancel()
        regionTask = Task {
            try? await Task.sleep(for: .seconds(max(5, 61 - Date().timeIntervalSince(lastGridFetch))))
            guard !Task.isCancelled else { return }
            await loadGrid(for: r, force: false)
        }
    }

    private func loadPointForecast() async {
        do {
            point = try await Weather.point(lat: place.lat, lon: place.lon)
            lastForecast = Date()
            computeWindows()
            computeNightScores()
        } catch {
            status = "Prévisions indisponibles"
        }
    }

    // MARK: - Astronomie

    private func computeAstronomy() {
        let lat = place.lat, lon = place.lon
        illumination = Astro.illumination(now)
        // Prochains lever et coucher de la Lune.
        var rise: Date?, set: Date?
        var start = now.addingTimeInterval(-1800)
        for _ in 0..<3 where rise == nil || set == nil {
            let t = Astro.moonTimes(from: start, lat: lat, lon: lon)
            if rise == nil { rise = t.rise }
            if set == nil { set = t.set }
            start = start.addingTimeInterval(86400)
        }
        moonRise = rise.map { MoonEvent(date: $0, azimuth: Astro.moon($0, lat: lat, lon: lon).az) }
        moonSet = set.map { MoonEvent(date: $0, azimuth: Astro.moon($0, lat: lat, lon: lon).az) }

        // Nuit en cours ou à venir : du coucher au lever du Soleil.
        let today = Astro.sunTimes(now, lat: lat, lon: lon)
        let ref: Date
        if let sr = today.sunrise, now < sr { ref = now.addingTimeInterval(-86400) } else { ref = now }
        let a = Astro.sunTimes(ref, lat: lat, lon: lon), b = Astro.sunTimes(ref.addingTimeInterval(86400), lat: lat, lon: lon)
        sun = Astro.SunTimes(sunrise: b.sunrise, sunset: a.sunset, nightEnd: b.nightEnd, night: a.night,
                             nauticalDawn: b.nauticalDawn, nauticalDusk: a.nauticalDusk, dawn: b.dawn, dusk: a.dusk)
        if let s = a.sunset, let e = b.sunrise {
            night = (s, e)
            var ups: [(Date, Date)] = []
            var cur: Date?
            var t = s
            while t <= e {
                let up = Astro.moon(t, lat: lat, lon: lon).alt > 0
                if up, cur == nil { cur = t }
                if !up, let c = cur { ups.append((c, t)); cur = nil }
                t = t.addingTimeInterval(600)
            }
            if let c = cur { ups.append((c, e)) }
            moonUp = ups
        }
        if phases.isEmpty || phases.first.map({ $0.date < now }) == true {
            phases = Astro.nextPhases(after: now).map { k, d in
                let il = Astro.illumination(d)
                return (k, d, MoonRenderer.image(size: 64, fraction: il.fraction, limbAngle: il.angle, earthshine: false))
            }
        }
        computeNightScores()
    }

    private func renderMoon() {
        lastMoonRender = Date()
        let il = Astro.illumination(now)
        let pos = Astro.moon(now, lat: place.lat, lon: place.lon)
        Task.detached(priority: .userInitiated) {
            // Vue depuis le lieu : le nord céleste tourne de l'angle parallactique par rapport au zénith.
            let img = MoonRenderer.image(size: 360, fraction: il.fraction, limbAngle: il.angle, rotation: pos.parallacticAngle)
            await MainActor.run { self.moonImage = img }
        }
    }

    private func computeNightScores() {
        guard let p = point, let n = night else { nightScores = []; return }
        nightScores = zip(p.times.indices, p.times).compactMap { i, t in
            guard t >= n.start.addingTimeInterval(-1800), t <= n.end else { return nil }
            return (t, PhotoScore.score(at: t, lat: p.lat, lon: p.lon, low: p.low[i], mid: p.mid[i], high: p.high[i], total: p.total[i]))
        }
    }

    // MARK: - Créneaux et meilleurs endroits

    private func computeWindows() {
        guard let p = point else { windows = []; return }
        var found: [PhotoWindow] = []
        var i = 0
        let start = now.addingTimeInterval(-3600)
        let scores = p.times.indices.map { j -> Double in
            p.times[j] < start ? 0 : PhotoScore.score(at: p.times[j], lat: p.lat, lon: p.lon, low: p.low[j], mid: p.mid[j], high: p.high[j], total: p.total[j])
        }
        while i < scores.count {
            guard scores[i] >= 45 else { i += 1; continue }
            var j = i
            while j + 1 < scores.count && scores[j + 1] >= 45 { j += 1 }
            let range = i...j
            let mean = range.map { scores[$0] }.reduce(0, +) / Double(range.count)
            let clear = range.map { 100 - p.total[$0] }.reduce(0, +) / Double(range.count)
            let mid = p.times[(i + j) / 2]
            let moonAlt = Astro.moon(mid, lat: p.lat, lon: p.lon).alt
            let frac = Astro.illumination(mid).fraction
            let moonText = moonAlt <= 0 ? "sans lune" : "Lune \(Int(frac * 100)) % levée"
            var w = PhotoWindow(start: p.times[i], end: p.times[j].addingTimeInterval(3600), score: Int(mean.rounded()),
                                clear: Int(clear.rounded()), moonText: moonText)
            let peak = range.max { scores[$0] < scores[$1] }!
            w.better = betterSpot(near: p.lat, lon: p.lon, at: p.times[peak], than: scores[peak])
            found.append(w)
            i = j + 1
        }
        windows = Array(found.sorted { $0.score > $1.score }.prefix(3)).sorted { $0.start < $1.start }
        if Self.log {
            for w in windows { Self.debug("créneau \(Fmt.dayHour(w.start))–\(Fmt.time(w.end)) indice \(w.score) ciel \(w.clear) % \(w.moonText) \(w.better ?? "")") }
            if let g = grid { Self.debug("grille \(g.rows)×\(g.cols) lat \(g.lat0)…\(g.latMax) lon \(g.lon0)…\(g.lonMax), \(g.hours) h") }
        }
    }

    /// Meilleur point de la grille à moins de 60 km, s'il dépasse nettement le lieu choisi.
    private func betterSpot(near lat: Double, lon: Double, at date: Date, than base: Double) -> String? {
        guard let g = grid, let h = g.hourIndex(date) else { return nil }
        var best: (Double, Double, Double)?
        for r in 0..<g.rows {
            for c in 0..<g.cols {
                let la = g.lat0 + Double(r) * g.dLat, lo = g.lon0 + Double(c) * g.dLon
                let km = distanceKm(lat, lon, la, lo)
                guard km <= 60 else { continue }
                let k = g.index(r, c, h)
                let s = PhotoScore.score(at: date, lat: la, lon: lo,
                                         low: Double(g.low[k]), mid: Double(g.mid[k]), high: Double(g.high[k]), total: Double(g.total[k]))
                if s > (best?.2 ?? -1) { best = (la, lo, s) }
            }
        }
        guard let b = best, b.2 >= base + 12 else { return nil }
        let km = Int(distanceKm(lat, lon, b.0, b.1).rounded())
        return "Mieux à \(km) km au \(bearingName(lat, lon, b.0, b.1)) (indice \(Int(b.2.rounded())))"
    }

    // MARK: - Image de la grille pour la carte

    func refreshGridImage() {
        guard let g = grid, layer != .satellite, let h = g.hourIndex(selectedDate) else {
            gridImage = nil; bestSpot = nil; return
        }
        // Valeur à chaque nœud de la grille : couverture totale ou indice photo.
        let date = selectedDate
        let frac = Astro.illumination(date).fraction
        var node = [Double](repeating: 0, count: g.rows * g.cols)
        var best: (Double, Double, Double)?
        for r in 0..<g.rows {
            for c in 0..<g.cols {
                let k = g.index(r, c, h)
                if layer == .forecast { node[r * g.cols + c] = Double(g.total[k]); continue }
                let la = g.lat0 + Double(r) * g.dLat, lo = g.lon0 + Double(c) * g.dLon
                let sunAlt = Astro.sun(date, lat: la, lon: lo).alt
                let moonAlt = sunAlt > -6 ? 0 : Astro.moon(date, lat: la, lon: lo).alt
                let s = PhotoScore.score(low: Double(g.low[k]), mid: Double(g.mid[k]), high: Double(g.high[k]), total: Double(g.total[k]),
                                         sunAlt: sunAlt, moonAlt: moonAlt, fraction: frac)
                node[r * g.cols + c] = s
                let seen = region.map { abs(la - $0.center.latitude) < $0.span.latitudeDelta * 0.45
                    && abs(lo - $0.center.longitude) < $0.span.longitudeDelta * 0.45 } ?? true
                if seen, s > (best?.2 ?? 0) { best = (la, lo, s) }
            }
        }
        // Image lissée : interpolation bilinéaire des valeurs (pas des couleurs), 16 pixels par maille.
        let f = 16, w = (g.cols - 1) * f + 1, ht = (g.rows - 1) * f + 1
        var px = [UInt8](repeating: 0, count: w * ht * 4)
        for j in 0..<ht {
            let fr = Double(ht - 1 - j) / Double(f)        // ligne 0 de l'image = nord
            let r0 = min(g.rows - 2, Int(fr)), tr = fr - Double(r0)
            for i in 0..<w {
                let fc = Double(i) / Double(f)
                let c0 = min(g.cols - 2, Int(fc)), tc = fc - Double(c0)
                let k = r0 * g.cols + c0
                let v = (node[k] * (1 - tc) + node[k + 1] * tc) * (1 - tr)
                    + (node[k + g.cols] * (1 - tc) + node[k + g.cols + 1] * tc) * tr
                let o = (j * w + i) * 4
                if layer == .forecast {
                    let a = UInt8(min(255, v / 100 * 0.7 * 255))
                    px[o] = a; px[o + 1] = a; px[o + 2] = a; px[o + 3] = a
                } else {
                    let (cr, cg, cb) = scoreColor(v)
                    let a = 0.5
                    px[o] = UInt8(cr * a * 255); px[o + 1] = UInt8(cg * a * 255); px[o + 2] = UInt8(cb * a * 255)
                    px[o + 3] = UInt8(a * 255)
                }
            }
        }
        gridImage = CGDataProvider(data: Data(px) as CFData).flatMap {
            CGImage(width: w, height: ht, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                    provider: $0, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        }
        bestSpot = layer == .score ? best.flatMap { $0.2 >= 20 ? ($0.0, $0.1, Int($0.2.rounded())) : nil } : nil
    }

    /// Valeurs au lieu choisi pour l'heure affichée.
    var selectedInfo: (clear: Int, low: Int, mid: Int, high: Int, score: Int)? {
        guard let g = grid, g.contains(lat: place.lat, lon: place.lon), let h = g.hourIndex(selectedDate) else { return nil }
        let lo = g.value(g.low, lat: place.lat, lon: place.lon, hour: h)
        let mi = g.value(g.mid, lat: place.lat, lon: place.lon, hour: h)
        let hi = g.value(g.high, lat: place.lat, lon: place.lon, hour: h)
        let to = g.value(g.total, lat: place.lat, lon: place.lon, hour: h)
        let s = PhotoScore.score(at: selectedDate, lat: place.lat, lon: place.lon, low: lo, mid: mi, high: hi, total: to)
        return (Int((100 - to).rounded()), Int(lo.rounded()), Int(mi.rounded()), Int(hi.rounded()), Int(s.rounded()))
    }
}

// MARK: - Outils

func scoreColor(_ s: Double) -> (Double, Double, Double) {
    // rouge (0) → jaune (50) → vert (100)
    let t = max(0, min(1, s / 100))
    if t < 0.5 { return (0.85, 0.33 + 0.37 * t * 2, 0.31 - 0.1 * t * 2) }
    return (0.85 - 0.59 * (t - 0.5) * 2, 0.70 + 0.05 * (t - 0.5) * 2, 0.21 + 0.27 * (t - 0.5) * 2)
}

func distanceKm(_ la1: Double, _ lo1: Double, _ la2: Double, _ lo2: Double) -> Double {
    let r = Double.pi / 180
    let a = sin((la2 - la1) * r / 2), b = sin((lo2 - lo1) * r / 2)
    return 2 * 6371 * asin(sqrt(a * a + cos(la1 * r) * cos(la2 * r) * b * b))
}

func bearingName(_ la1: Double, _ lo1: Double, _ la2: Double, _ lo2: Double) -> String {
    let r = Double.pi / 180
    let y = sin((lo2 - lo1) * r) * cos(la2 * r)
    let x = cos(la1 * r) * sin(la2 * r) - sin(la1 * r) * cos(la2 * r) * cos((lo2 - lo1) * r)
    let deg = (atan2(y, x) / r + 360).truncatingRemainder(dividingBy: 360)
    let names = ["N", "N-E", "E", "S-E", "S", "S-O", "O", "N-O"]
    return names[Int((deg + 22.5) / 45) % 8]
}
