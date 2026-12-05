import SwiftUI

/// Partie droite : carte, choix de la couche, heure de la prévision, légende et valeurs au lieu choisi.
struct MapPanel: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ZStack {
            if model.mapAlive { MapView(model: model) } else { Theme.bg }
            VStack(spacing: 0) {
                toolbar
                Spacer()
                HStack(alignment: .bottom) {
                    legend
                    Spacer()
                    if let info = model.selectedInfo, model.layer != .satellite { infoBox(info) }
                }
                .padding(.horizontal, 12)
                .padding(.top, 12)
                .padding(.bottom, model.layer == .satellite ? 30 : 12)
                if model.layer != .satellite { hourBar }
            }
        }
    }

    private var toolbar: some View {
        HStack(spacing: 12) {
            Picker("", selection: $model.layer) {
                ForEach(MapLayer.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 380)
            Toggle(isOn: $model.radarOn) { Label("Pluie (radar)", systemImage: "cloud.rain") }
                .toggleStyle(.button)
            Spacer()
            if let s = model.status {
                Text(s).font(.caption).foregroundStyle(.orange)
            }
            Button { model.refreshNow() } label: { Image(systemName: "arrow.clockwise") }
                .help("Recharger satellite, radar et prévisions")
        }
        .padding(10)
        .background(.ultraThinMaterial)
    }

    private var legend: some View {
        VStack(alignment: .leading, spacing: 5) {
            switch model.layer {
            case .satellite:
                Label("Nuages vus par Meteosat (toutes les 15 min)", systemImage: "cloud.fill")
            case .forecast:
                Text("Couverture nuageuse prévue")
                gradientBar([.clear, .white.opacity(0.8)], "0 %", "100 %")
            case .score:
                Text("Indice photo (ciel, nuit, Lune)")
                gradientBar([Theme.score(0), Theme.score(50), Theme.score(100)], "0", "100")
            }
            if model.radarOn { Label("Pluie : radar RainViewer", systemImage: "cloud.rain").foregroundStyle(Theme.dim) }
        }
        .font(.system(size: 11))
        .padding(10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10))
    }

    private func gradientBar(_ colors: [Color], _ a: String, _ b: String) -> some View {
        HStack(spacing: 6) {
            Text(a).foregroundStyle(Theme.dim)
            LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing)
                .frame(width: 140, height: 8)
                .background(Color.black.opacity(0.5))
                .clipShape(Capsule())
            Text(b).foregroundStyle(Theme.dim)
        }
    }

    private func infoBox(_ i: (clear: Int, low: Int, mid: Int, high: Int, score: Int)) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(model.place.name).font(.system(size: 12, weight: .semibold))
            Text(Fmt.dayHour(model.selectedDate)).font(.system(size: 11)).foregroundStyle(Theme.dim)
            HStack(spacing: 10) {
                VStack(alignment: .leading) {
                    Text("Ciel dégagé \(i.clear) %").font(.system(size: 12))
                    Text("bas \(i.low) · moyens \(i.mid) · hauts \(i.high) %").font(.system(size: 10.5)).foregroundStyle(Theme.dim)
                }
                Text("\(i.score)")
                    .font(.system(size: 15, weight: .bold).monospacedDigit())
                    .foregroundStyle(.black.opacity(0.8))
                    .frame(width: 36, height: 30)
                    .background(Theme.score(i.score), in: RoundedRectangle(cornerRadius: 7))
            }
        }
        .padding(10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10))
    }

    private var hourBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "clock").foregroundStyle(Theme.dim)
            Text(Fmt.dayHour(model.selectedDate).capitalizedFirst)
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .frame(width: 150, alignment: .leading)
            Slider(value: Binding(get: { Double(model.hourOffset) }, set: { model.hourOffset = Int($0.rounded()) }),
                   in: 0...47, step: 1)
            Button("Maintenant") { model.hourOffset = 0 }.disabled(model.hourOffset == 0)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(.ultraThinMaterial)
    }
}
