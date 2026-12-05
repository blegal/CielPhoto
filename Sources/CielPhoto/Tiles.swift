import Foundation
import MapKit
import ImageIO
import UniformTypeIdentifiers

/// Couche de tuiles avec retraitement d'image, cache mémoire borné et agrandissement
/// des tuiles au-delà du zoom natif de la source (une seule requête par tuile parente).
class ProcessedTileOverlay: MKTileOverlay {
    /// Zoom maximal servi par la source ; au-delà, la tuile parente est découpée et agrandie.
    var nativeMaxZ = 8
    /// À incrémenter pour forcer le rechargement (nouvelle image satellite, nouveau radar).
    var version = 0

    private let cache: NSCache<NSString, NSData> = {
        let c = NSCache<NSString, NSData>()
        c.countLimit = 160
        c.totalCostLimit = 12 * 1024 * 1024
        return c
    }()
    private let lock = NSLock()
    private var inflight: [String: [(Data?) -> Void]] = [:]

    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil
        c.timeoutIntervalForRequest = 30
        c.httpMaximumConnectionsPerHost = 4
        return URLSession(configuration: c)
    }()

    init() {
        super.init(urlTemplate: nil)
        canReplaceMapContent = false
        tileSize = CGSize(width: 256, height: 256)
        minimumZ = 1
        maximumZ = 14
    }

    func sourceURL(x: Int, y: Int, z: Int) -> URL? { nil }
    func process(_ data: Data) -> Data? { data }

    override func loadTile(at path: MKTileOverlayPath, result: @escaping (Data?, Error?) -> Void) {
        if path.z <= nativeMaxZ {
            fetch(x: path.x, y: path.y, z: path.z) { result($0, nil) }
            return
        }
        let s = 1 << (path.z - nativeMaxZ)
        fetch(x: path.x / s, y: path.y / s, z: nativeMaxZ) { data in
            guard let data else { result(nil, nil); return }
            result(Self.crop(data, subX: path.x % s, subY: path.y % s, scale: s), nil)
        }
    }

    /// Tuile native retraitée, depuis le cache ou la source ; les demandes simultanées sont regroupées.
    private func fetch(x: Int, y: Int, z: Int, _ done: @escaping (Data?) -> Void) {
        let key = "\(version)/\(z)/\(x)/\(y)"
        if let d = cache.object(forKey: key as NSString) { done(d as Data); return }
        lock.lock()
        if inflight[key] != nil { inflight[key]!.append(done); lock.unlock(); return }
        inflight[key] = [done]
        lock.unlock()

        func finish(_ d: Data?) {
            if let d { cache.setObject(d as NSData, forKey: key as NSString, cost: d.count) }
            lock.lock()
            let waiters = inflight.removeValue(forKey: key) ?? []
            lock.unlock()
            waiters.forEach { $0(d) }
        }
        guard let url = sourceURL(x: x, y: y, z: z) else { finish(nil); return }
        Self.session.dataTask(with: url) { [weak self] data, resp, _ in
            guard let self, let data, (resp as? HTTPURLResponse)?.statusCode == 200 else { finish(nil); return }
            finish(self.process(data))
        }.resume()
    }

    // MARK: Outils d'image

    static func decode(_ data: Data) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    static func encodePNG(_ img: CGImage) -> Data? {
        let out = NSMutableData()
        guard let dst = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dst, img, nil)
        return CGImageDestinationFinalize(dst) ? out as Data : nil
    }

    static func rgbaContext(_ w: Int, _ h: Int) -> CGContext? {
        CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    private static func crop(_ data: Data, subX: Int, subY: Int, scale: Int) -> Data? {
        guard let img = decode(data) else { return nil }
        let w = Double(img.width) / Double(scale), h = Double(img.height) / Double(scale)
        guard let part = img.cropping(to: CGRect(x: Double(subX) * w, y: Double(subY) * h, width: w, height: h)),
              let ctx = rgbaContext(256, 256) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(part, in: CGRect(x: 0, y: 0, width: 256, height: 256))
        return ctx.makeImage().flatMap(encodePNG)
    }
}

/// Masque nuageux de Meteosat (EUMETSAT, WMS sans clé) : seuls les pixels « nuage » sont gardés, en blanc translucide.
final class CloudMaskOverlay: ProcessedTileOverlay {
    override init() {
        super.init()
        nativeMaxZ = 8
    }

    override func sourceURL(x: Int, y: Int, z: Int) -> URL? {
        let o = 20037508.342789244
        let size = 2 * o / Double(1 << z)
        let minX = -o + Double(x) * size, maxY = o - Double(y) * size
        let bbox = String(format: "%.1f,%.1f,%.1f,%.1f", minX, maxY - size, minX + size, maxY)
        return URL(string: "https://view.eumetsat.int/geoserver/wms?service=WMS&version=1.3.0&request=GetMap"
            + "&layers=msg_fes:clm&styles=&format=image/png&transparent=true&crs=EPSG:3857"
            + "&bbox=\(bbox)&width=256&height=256&v=\(version)")
    }

    /// Blanc (nuage) → blanc translucide ; vert / bleu (ciel clair sur terre / mer) → transparent.
    override func process(_ data: Data) -> Data? {
        guard let img = Self.decode(data), let ctx = Self.rgbaContext(img.width, img.height) else { return nil }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        guard let buf = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        for i in 0..<(img.width * img.height) {
            let k = i * 4
            let cloud = buf[k] > 200 && buf[k + 1] > 200 && buf[k + 2] > 200 && buf[k + 3] > 200
            let a: UInt8 = cloud ? 135 : 0
            buf[k] = a; buf[k + 1] = a; buf[k + 2] = a; buf[k + 3] = a   // blanc prémultiplié
        }
        return ctx.makeImage().flatMap(Self.encodePNG)
    }
}

/// Radar de précipitations RainViewer (sans clé, zoom natif ≤ 7).
final class RadarOverlay: ProcessedTileOverlay {
    var pathURL: String?   // « https://tilecache.rainviewer.com/v2/radar/abcdef »

    override init() {
        super.init()
        nativeMaxZ = 7
    }

    override func sourceURL(x: Int, y: Int, z: Int) -> URL? {
        guard let p = pathURL else { return nil }
        return URL(string: "\(p)/256/\(z)/\(x)/\(y)/2/1_1.png")
    }

    /// Chemin de la dernière image radar disponible.
    static func latestPath() async -> String? {
        struct Frame: Decodable { let path: String }
        struct Radar: Decodable { let past: [Frame] }
        struct Maps: Decodable { let host: String; let radar: Radar }
        guard let url = URL(string: "https://api.rainviewer.com/public/weather-maps.json"),
              let (data, _) = try? await session.data(from: url),
              let maps = try? JSONDecoder().decode(Maps.self, from: data),
              let last = maps.radar.past.last else { return nil }
        return maps.host + last.path
    }
}

// MARK: - Grille colorée (prévision de nuages, indice photo)

final class GridOverlay: NSObject, MKOverlay {
    let coordinate: CLLocationCoordinate2D
    let boundingMapRect: MKMapRect
    /// Image de la grille (nœuds aux coins), ligne 0 au nord ; remplacée à chaque changement d'heure ou de couche.
    var image: CGImage?

    init(grid: CloudGrid) {
        let nw = MKMapPoint(CLLocationCoordinate2D(latitude: grid.latMax, longitude: grid.lon0))
        let se = MKMapPoint(CLLocationCoordinate2D(latitude: grid.lat0, longitude: grid.lonMax))
        boundingMapRect = MKMapRect(x: nw.x, y: nw.y, width: se.x - nw.x, height: se.y - nw.y)
        coordinate = CLLocationCoordinate2D(latitude: (grid.lat0 + grid.latMax) / 2, longitude: (grid.lon0 + grid.lonMax) / 2)
    }
}

final class GridRenderer: MKOverlayRenderer {
    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in context: CGContext) {
        guard let g = overlay as? GridOverlay, let img = g.image else { return }
        let r = rect(for: g.boundingMapRect)
        context.saveGState()
        context.interpolationQuality = .high
        context.translateBy(x: r.minX, y: r.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(img, in: CGRect(x: 0, y: 0, width: r.width, height: r.height))
        context.restoreGState()
    }
}
