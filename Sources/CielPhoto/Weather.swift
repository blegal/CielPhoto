import Foundation

/// Prévisions horaires de couverture nuageuse (Open-Meteo, sans clé) sur une grille de points.
struct CloudGrid {
    let lat0: Double, lon0: Double        // coin sud-ouest (premier point)
    let dLat: Double, dLon: Double
    let rows: Int, cols: Int
    let times: [Date]                     // heures communes à tous les points
    /// Couvertures en % (point p = r * cols + c, heure h) : indice p * hours + h.
    let low: [UInt8], mid: [UInt8], high: [UInt8], total: [UInt8]
    let fetched: Date

    var hours: Int { times.count }
    var latMax: Double { lat0 + Double(rows - 1) * dLat }
    var lonMax: Double { lon0 + Double(cols - 1) * dLon }

    func contains(lat: Double, lon: Double) -> Bool {
        lat >= lat0 && lat <= latMax && lon >= lon0 && lon <= lonMax
    }

    /// Indice de l'heure la plus proche de `date`, nil hors de la plage.
    func hourIndex(_ date: Date) -> Int? {
        guard let first = times.first else { return nil }
        let i = Int((date.timeIntervalSince(first) / 3600).rounded())
        return i >= 0 && i < hours ? i : nil
    }

    func index(_ r: Int, _ c: Int, _ h: Int) -> Int { (r * cols + c) * hours + h }

    /// Interpolation bilinéaire d'une couche en un point.
    func value(_ layer: [UInt8], lat: Double, lon: Double, hour h: Int) -> Double {
        let fr = max(0, min(Double(rows - 1), (lat - lat0) / dLat))
        let fc = max(0, min(Double(cols - 1), (lon - lon0) / dLon))
        let r0 = Int(fr), c0 = Int(fc)
        let r1 = min(rows - 1, r0 + 1), c1 = min(cols - 1, c0 + 1)
        let tr = fr - Double(r0), tc = fc - Double(c0)
        func v(_ r: Int, _ c: Int) -> Double { Double(layer[index(r, c, h)]) }
        return (v(r0, c0) * (1 - tc) + v(r0, c1) * tc) * (1 - tr) + (v(r1, c0) * (1 - tc) + v(r1, c1) * tc) * tr
    }
}

/// Prévision horaire en un seul point (pour les créneaux du lieu choisi).
struct PointForecast {
    let lat: Double, lon: Double
    let times: [Date]
    let low: [Double], mid: [Double], high: [Double], total: [Double]
}

enum Weather {
    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil
        c.timeoutIntervalForRequest = 30
        return URLSession(configuration: c)
    }()

    private struct Hourly: Decodable {
        let time: [Double]
        let cloud_cover: [Double?]
        let cloud_cover_low: [Double?]
        let cloud_cover_mid: [Double?]
        let cloud_cover_high: [Double?]
    }
    private struct Location: Decodable { let hourly: Hourly }

    private static func request(lats: [Double], lons: [Double], days: Int) async throws -> [Location] {
        var c = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        let f = { (v: Double) in String(format: "%.3f", v) }
        c.queryItems = [
            URLQueryItem(name: "latitude", value: lats.map(f).joined(separator: ",")),
            URLQueryItem(name: "longitude", value: lons.map(f).joined(separator: ",")),
            URLQueryItem(name: "hourly", value: "cloud_cover,cloud_cover_low,cloud_cover_mid,cloud_cover_high"),
            URLQueryItem(name: "forecast_days", value: String(days)),
            URLQueryItem(name: "timeformat", value: "unixtime"),
            URLQueryItem(name: "timezone", value: "GMT"),
        ]
        let (data, resp) = try await session.data(from: c.url!)
        if let code = (resp as? HTTPURLResponse)?.statusCode, code == 429 {
            throw NSError(domain: "CielPhoto", code: code,
                          userInfo: [NSLocalizedDescriptionKey: "Limite d'Open-Meteo atteinte, nouvel essai sous peu."])
        }
        if let code = (resp as? HTTPURLResponse)?.statusCode, code != 200 {
            throw NSError(domain: "CielPhoto", code: code,
                          userInfo: [NSLocalizedDescriptionKey: "Prévisions Open-Meteo indisponibles (HTTP \(code))."])
        }
        if lats.count == 1 { return [try JSONDecoder().decode(Location.self, from: data)] }
        return try JSONDecoder().decode([Location].self, from: data)
    }

    /// Grille d'environ `cols` × `rows` points couvrant le rectangle donné, sur 3 jours.
    static func grid(latMin: Double, latMax: Double, lonMin: Double, lonMax: Double,
                     cols: Int = 12, rows: Int = 9) async throws -> CloudGrid {
        let dLat = (latMax - latMin) / Double(rows - 1), dLon = (lonMax - lonMin) / Double(cols - 1)
        var lats: [Double] = [], lons: [Double] = []
        for r in 0..<rows { for c in 0..<cols { lats.append(latMin + Double(r) * dLat); lons.append(lonMin + Double(c) * dLon) } }
        let locs = try await request(lats: lats, lons: lons, days: 3)
        guard let first = locs.first else { throw URLError(.badServerResponse) }
        let hours = first.hourly.time.count
        let n = rows * cols * hours
        var low = [UInt8](repeating: 0, count: n), mid = low, high = low, total = low
        for (p, loc) in locs.enumerated() where p < rows * cols {
            let h = loc.hourly
            for t in 0..<min(hours, h.time.count) {
                let k = p * hours + t
                low[k] = UInt8(clamping: Int((h.cloud_cover_low[t] ?? 0).rounded()))
                mid[k] = UInt8(clamping: Int((h.cloud_cover_mid[t] ?? 0).rounded()))
                high[k] = UInt8(clamping: Int((h.cloud_cover_high[t] ?? 0).rounded()))
                total[k] = UInt8(clamping: Int((h.cloud_cover[t] ?? 0).rounded()))
            }
        }
        return CloudGrid(lat0: latMin, lon0: lonMin, dLat: dLat, dLon: dLon, rows: rows, cols: cols,
                         times: first.hourly.time.map { Date(timeIntervalSince1970: $0) },
                         low: low, mid: mid, high: high, total: total, fetched: Date())
    }

    static func point(lat: Double, lon: Double) async throws -> PointForecast {
        guard let loc = try await request(lats: [lat], lons: [lon], days: 4).first else { throw URLError(.badServerResponse) }
        let h = loc.hourly
        return PointForecast(lat: lat, lon: lon, times: h.time.map { Date(timeIntervalSince1970: $0) },
                             low: h.cloud_cover_low.map { $0 ?? 0 }, mid: h.cloud_cover_mid.map { $0 ?? 0 },
                             high: h.cloud_cover_high.map { $0 ?? 0 }, total: h.cloud_cover.map { $0 ?? 0 })
    }
}

// MARK: - Indice photo du ciel

enum PhotoScore {
    /// Part du ciel dégagé (0…1) : les nuages bas gênent le plus, les voiles d'altitude le moins.
    /// Les modèles combinés d'Open-Meteo donnent parfois une couverture totale et des couches incohérentes
    /// (couverture totale de 87 % sans aucune couche) : on garde la plus pessimiste des deux estimations.
    static func clearness(low: Double, mid: Double, high: Double, total: Double) -> Double {
        min((1 - low / 100) * (1 - 0.8 * mid / 100) * (1 - 0.5 * high / 100), 1 - 0.9 * total / 100)
    }

    /// Obscurité selon la hauteur du Soleil : 1 en nuit astronomique, 0 avant la fin du crépuscule civil.
    static func darkness(sunAlt: Double) -> Double {
        if sunAlt <= -18 { return 1 }
        if sunAlt <= -12 { return 0.55 + 0.45 * (-12 - sunAlt) / 6 }
        if sunAlt <= -6 { return 0.55 * (-6 - sunAlt) / 6 }
        return 0
    }

    /// Gêne de la Lune : nulle si elle est couchée, forte si elle est pleine et haute.
    static func moonFactor(moonAlt: Double, fraction: Double) -> Double {
        guard moonAlt > -0.5 else { return 1 }
        return 1 - 0.85 * fraction * min(1, (moonAlt + 1) / 20)
    }

    static func score(low: Double, mid: Double, high: Double, total: Double, sunAlt: Double, moonAlt: Double, fraction: Double) -> Double {
        100 * clearness(low: low, mid: mid, high: high, total: total) * darkness(sunAlt: sunAlt) * moonFactor(moonAlt: moonAlt, fraction: fraction)
    }

    /// Indice photo en un lieu et une date, avec couvertures données.
    static func score(at date: Date, lat: Double, lon: Double, low: Double, mid: Double, high: Double, total: Double) -> Double {
        let s = Astro.sun(date, lat: lat, lon: lon).alt
        if s > -6 { return 0 }
        let m = Astro.moon(date, lat: lat, lon: lon).alt
        let f = Astro.illumination(date).fraction
        return score(low: low, mid: mid, high: high, total: total, sunAlt: s, moonAlt: m, fraction: f)
    }
}
