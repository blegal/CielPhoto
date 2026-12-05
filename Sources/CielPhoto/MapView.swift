import SwiftUI
import MapKit

/// Carte MapKit sombre avec les couches nuageuses ; un clic choisit le lieu.
struct MapView: NSViewRepresentable {
    @ObservedObject var model: AppModel

    func makeCoordinator() -> Coordinator { Coordinator(model) }

    func makeNSView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.appearance = NSAppearance(named: .darkAqua)
        map.preferredConfiguration = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        map.pointOfInterestFilter = .excludingAll
        map.showsZoomControls = true
        map.showsScale = true
        map.showsCompass = false
        map.isRotateEnabled = false
        map.isPitchEnabled = false
        map.delegate = context.coordinator
        map.setRegion(model.region ?? MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: model.place.lat, longitude: model.place.lon),
                                                         span: MKCoordinateSpan(latitudeDelta: 4, longitudeDelta: 7)), animated: false)
        let click = NSClickGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.clicked(_:)))
        click.delaysPrimaryMouseButtonEvents = false
        map.addGestureRecognizer(click)
        context.coordinator.map = map
        context.coordinator.sync()
        return map
    }

    func updateNSView(_ map: MKMapView, context: Context) { context.coordinator.sync() }

    @MainActor
    final class Coordinator: NSObject, MKMapViewDelegate {
        let model: AppModel
        weak var map: MKMapView?
        private let clouds = CloudMaskOverlay()
        private let radar = RadarOverlay()
        private var gridOverlay: GridOverlay?
        private var gridStamp: Date?
        private var placePin: PinOverlay?
        private var bestPin: PinOverlay?
        private var lastPlace: Place?
        private var lastBest: (Double, Double)?
        private var lastImage: CGImage?

        init(_ model: AppModel) {
            self.model = model
            super.init()
        }

        /// Met la carte en accord avec le modèle, sans rien recréer d'inutile.
        func sync() {
            guard let map else { return }
            if AppModel.log { AppModel.debug("sync") }
            let showClouds = model.layer == .satellite
            setOverlay(clouds, shown: showClouds, level: .aboveRoads, in: map)
            if showClouds && clouds.version != model.satelliteVersion {
                clouds.version = model.satelliteVersion
                (map.renderer(for: clouds) as? MKTileOverlayRenderer)?.reloadData()
            }

            let showRadar = model.radarOn && model.radarPath != nil
            if showRadar && radar.pathURL != model.radarPath {
                radar.pathURL = model.radarPath
                radar.version += 1
                (map.renderer(for: radar) as? MKTileOverlayRenderer)?.reloadData()
            }
            setOverlay(radar, shown: showRadar, level: .aboveLabels, in: map)

            if let grid = model.grid, let image = model.gridImage {
                if gridStamp != grid.fetched {
                    if let old = gridOverlay { map.removeOverlay(old) }
                    let o = GridOverlay(grid: grid)
                    o.image = image
                    gridOverlay = o
                    gridStamp = grid.fetched
                    lastImage = image
                    map.insertOverlay(o, at: 0, level: .aboveRoads)
                } else if lastImage !== image, let o = gridOverlay {
                    o.image = image
                    lastImage = image
                    map.renderer(for: o)?.setNeedsDisplay()
                }
            } else if let old = gridOverlay {
                map.removeOverlay(old)
                gridOverlay = nil
                gridStamp = nil
                lastImage = nil
            }

            if lastPlace != model.place {
                let moved = lastPlace.map { $0.lat != model.place.lat || $0.lon != model.place.lon } ?? true
                lastPlace = model.place
                if moved {
                    let c = CLLocationCoordinate2D(latitude: model.place.lat, longitude: model.place.lon)
                    if let old = placePin { map.removeOverlay(old) }
                    let p = PinOverlay(c, color: NSColor(red: 1, green: 0.8, blue: 0.3, alpha: 1), symbol: "camera.fill")
                    placePin = p
                    map.addOverlay(p, level: .aboveLabels)
                    if !map.visibleMapRect.contains(MKMapPoint(c)) { map.setCenter(c, animated: true) }
                }
            }
            let best = model.bestSpot.map { ($0.lat, $0.lon) }
            if best?.0 != lastBest?.0 || best?.1 != lastBest?.1 {
                lastBest = best
                if let old = bestPin { map.removeOverlay(old); bestPin = nil }
                if let b = best {
                    let p = PinOverlay(CLLocationCoordinate2D(latitude: b.0, longitude: b.1),
                                       color: NSColor(red: 0.26, green: 0.75, blue: 0.48, alpha: 1), symbol: "star.fill")
                    bestPin = p
                    map.addOverlay(p, level: .aboveLabels)
                }
            }
        }

        private func setOverlay(_ o: MKOverlay, shown: Bool, level: MKOverlayLevel, in map: MKMapView) {
            let present = map.overlays.contains { $0 === o }
            if shown && !present { map.addOverlay(o, level: level) }
            if !shown && present { map.removeOverlay(o) }
        }

        @objc func clicked(_ g: NSClickGestureRecognizer) {
            guard let map else { return }
            let p = g.location(in: map)
            // Laisse les clics sur les annotations et les commandes de zoom à la carte.
            if let hit = map.hitTest(p), hit is MKAnnotationView || hit.superview is MKAnnotationView { return }
            let c = map.convert(p, toCoordinateFrom: map)
            model.select(lat: c.latitude, lon: c.longitude)
        }

        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            if AppModel.log { AppModel.debug("région \(mapView.region.center.latitude) \(mapView.region.span.latitudeDelta)") }
            model.regionChanged(mapView.region)
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let t = overlay as? CloudMaskOverlay {
                let r = MKTileOverlayRenderer(tileOverlay: t)
                r.alpha = 0.9
                return r
            }
            if let t = overlay as? RadarOverlay {
                let r = MKTileOverlayRenderer(tileOverlay: t)
                r.alpha = 0.75
                return r
            }
            if let g = overlay as? GridOverlay { return GridRenderer(overlay: g) }
            if let p = overlay as? PinOverlay { return PinRenderer(overlay: p) }
            return MKOverlayRenderer(overlay: overlay)
        }
    }
}

/// Repère dessiné dans une couche plutôt qu'en annotation : sur macOS, la moindre vue d'annotation
/// fait redessiner MapKit en continu (≈ 5 % de CPU fenêtre immobile).
final class PinOverlay: NSObject, MKOverlay {
    let coordinate: CLLocationCoordinate2D
    let boundingMapRect: MKMapRect
    let image: CGImage?

    init(_ c: CLLocationCoordinate2D, color: NSColor, symbol: String) {
        coordinate = c
        let p = MKMapPoint(c), half = 6_000_000.0   // assez grand pour le repère au zoom le plus faible
        boundingMapRect = MKMapRect(x: p.x - half, y: p.y - half, width: 2 * half, height: 2 * half)
        let size = 80   // 40 points en Retina
        let img = NSImage(size: NSSize(width: size, height: size), flipped: false) { r in
            let circle = NSBezierPath(ovalIn: r.insetBy(dx: 5, dy: 5))
            color.setFill(); circle.fill()
            NSColor.black.withAlphaComponent(0.55).setStroke(); circle.lineWidth = 4; circle.stroke()
            let cfg = NSImage.SymbolConfiguration(pointSize: 34, weight: .semibold)
                .applying(.init(paletteColors: [NSColor(white: 0.1, alpha: 1)]))
            if let g = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(cfg) {
                g.draw(in: NSRect(x: r.midX - g.size.width / 2, y: r.midY - g.size.height / 2, width: g.size.width, height: g.size.height))
            }
            return true
        }
        image = img.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }
}

final class PinRenderer: MKOverlayRenderer {
    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in context: CGContext) {
        guard let p = overlay as? PinOverlay, let img = p.image else { return }
        let side = 40 / zoomScale   // 40 points à l'écran, quel que soit le zoom
        let c = point(for: MKMapPoint(p.coordinate))
        let r = CGRect(x: c.x - side / 2, y: c.y - side / 2, width: side, height: side)
        guard r.intersects(rect(for: mapRect)) else { return }
        context.saveGState()
        context.interpolationQuality = .high
        context.translateBy(x: r.minX, y: r.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(img, in: CGRect(origin: .zero, size: r.size))
        context.restoreGState()
    }
}
