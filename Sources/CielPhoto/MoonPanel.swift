import SwiftUI

/// Colonne de gauche : Lune, éphémérides, nuit à venir, prochaines phases et meilleurs créneaux.
struct MoonPanel: View {
    @EnvironmentObject var model: AppModel
    @State private var query = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                moon
                ephemerides
                NightTimeline()
                phases
                windows
            }
            .padding(18)
        }
        .scrollIndicators(.never)
        .background(Theme.panel)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "mappin.and.ellipse").foregroundStyle(Theme.moon)
                Text(model.place.name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                Spacer()
            }
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.faint)
                TextField("Chercher un lieu…", text: $query)
                    .textFieldStyle(.plain)
                    .onSubmit {
                        let q = query.trimmingCharacters(in: .whitespaces)
                        guard !q.isEmpty else { return }
                        Task { await model.search(q) }
                    }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
            Text("ou cliquez sur la carte").font(.caption).foregroundStyle(Theme.faint)
        }
    }

    private var moon: some View {
        let il = model.illumination
        return VStack(spacing: 6) {
            ZStack {
                Circle()
                    .fill(RadialGradient(colors: [Theme.moon.opacity(0.10 + 0.12 * il.fraction), .clear],
                                         center: .center, startRadius: 70, endRadius: 140))
                    .frame(width: 250, height: 250)
                if let img = model.moonImage {
                    Image(decorative: img, scale: 1)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 180, height: 180)
                } else {
                    Circle().fill(Color.white.opacity(0.03)).frame(width: 180, height: 180)
                }
            }
            .frame(height: 200)
            Text(Astro.phaseName(il.phase))
                .font(.system(size: 22, weight: .semibold, design: .serif))
            Text("Éclairée à \(Int((il.fraction * 100).rounded())) % · \(Astro.age(il.phase).formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "fr_FR")))) jours")
                .font(.callout).foregroundStyle(Theme.dim)
            Text("Vue depuis \(model.place.name), zénith en haut")
                .font(.caption2).foregroundStyle(Theme.faint)
        }
        .frame(maxWidth: .infinity)
    }

    private var ephemerides: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
            event("moonrise", "Lever de la Lune", model.moonRise?.date,
                  model.moonRise.map { "azimut \(Int($0.azimuth.rounded()))° \(Fmt.compass($0.azimuth))" })
            event("moonset", "Coucher de la Lune", model.moonSet?.date,
                  model.moonSet.map { "azimut \(Int($0.azimuth.rounded()))° \(Fmt.compass($0.azimuth))" })
            event("sunset", "Coucher du Soleil", model.sun.sunset,
                  model.sun.dusk.map { "fin du crépuscule \(Fmt.time($0))" })
            event("sparkles", "Nuit noire", model.sun.night,
                  model.sun.nightEnd.map { "jusqu'à \(Fmt.time($0))" } ?? "pas de nuit astronomique")
        }
    }

    private func event(_ icon: String, _ title: String, _ date: Date?, _ detail: String?) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Image(systemName: icon).font(.system(size: 11)).foregroundStyle(Theme.moon)
                    Text(title).font(.system(size: 11)).foregroundStyle(Theme.dim)
                }
                Text(Fmt.time(date)).font(.system(size: 22, weight: .medium).monospacedDigit())
                Text(date.map { Fmt.relativeDay($0, now: model.now) } ?? "—")
                    .font(.system(size: 11)).foregroundStyle(Theme.faint)
                if let detail { Text(detail).font(.system(size: 11)).foregroundStyle(Theme.dim).lineLimit(1) }
            }
        }
    }

    private var phases: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle("Prochaines phases")
            HStack(spacing: 0) {
                ForEach(Array(model.phases.enumerated()), id: \.offset) { _, p in
                    VStack(spacing: 5) {
                        if let img = p.image {
                            Image(decorative: img, scale: 1).resizable().frame(width: 38, height: 38)
                        }
                        Text(p.kind.name).font(.system(size: 10.5)).foregroundStyle(Theme.dim)
                            .lineLimit(1).minimumScaleFactor(0.8)
                        Text(Fmt.day(p.date)).font(.system(size: 11, weight: .medium))
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }

    private var windows: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle("Meilleurs créneaux ici")
            if model.windows.isEmpty {
                Card {
                    Text("Aucun créneau favorable dans les 3 prochaines nuits (nuages, Lune ou jour).")
                        .font(.callout).foregroundStyle(Theme.dim)
                }
            }
            ForEach(model.windows) { w in
                Card {
                    HStack(alignment: .top, spacing: 12) {
                        Text("\(w.score)")
                            .font(.system(size: 17, weight: .bold).monospacedDigit())
                            .foregroundStyle(.black.opacity(0.8))
                            .frame(width: 42, height: 42)
                            .background(Theme.score(w.score), in: RoundedRectangle(cornerRadius: 9))
                        VStack(alignment: .leading, spacing: 3) {
                            Text("\(Fmt.relativeDay(w.start, now: model.now).capitalizedFirst), \(Fmt.time(w.start)) – \(Fmt.time(w.end))")
                                .font(.system(size: 13, weight: .semibold))
                            Text("Ciel dégagé à \(w.clear) % · \(w.moonText)")
                                .font(.system(size: 11.5)).foregroundStyle(Theme.dim)
                            if let b = w.better {
                                Label(b, systemImage: "arrow.triangle.turn.up.right.diamond")
                                    .font(.system(size: 11.5)).foregroundStyle(Color(red: 0.45, green: 0.85, blue: 0.6))
                            }
                        }
                    }
                }
            }
        }
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

/// Frise de la nuit : obscurité selon le Soleil, présence de la Lune, indice photo heure par heure.
struct NightTimeline: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle("La nuit qui vient")
            if let n = model.night {
                Canvas { ctx, size in draw(ctx, size, n.start.addingTimeInterval(-1800), n.end.addingTimeInterval(1800)) }
                    .frame(height: 92)
                HStack(spacing: 12) {
                    legend(Color(red: 0.3, green: 0.4, blue: 0.75), "crépuscule")
                    legend(Theme.moon.opacity(0.7), "Lune levée")
                    legend(Color(red: 0.35, green: 0.85, blue: 0.55), "indice photo")
                }
                .font(.system(size: 10.5)).foregroundStyle(Theme.dim)
            } else {
                Text("Pas de nuit (jour polaire).").foregroundStyle(Theme.dim)
            }
        }
    }

    private func legend(_ c: Color, _ t: String) -> some View {
        HStack(spacing: 4) { RoundedRectangle(cornerRadius: 2).fill(c).frame(width: 10, height: 6); Text(t) }
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize, _ t0: Date, _ t1: Date) {
        let span = t1.timeIntervalSince(t0)
        let band = CGRect(x: 0, y: 14, width: size.width, height: size.height - 30)
        func x(_ t: Date) -> CGFloat { CGFloat(t.timeIntervalSince(t0) / span) * size.width }

        // Fond : du bleu crépusculaire au noir selon la hauteur du Soleil.
        let step: CGFloat = 4
        var px: CGFloat = 0
        while px < size.width {
            let t = t0.addingTimeInterval(Double(px / size.width) * span)
            let d = PhotoScore.darkness(sunAlt: Astro.sun(t, lat: model.place.lat, lon: model.place.lon).alt)
            let c = Color(red: 0.30 * (1 - d) + 0.02 * d, green: 0.40 * (1 - d) + 0.03 * d, blue: 0.75 * (1 - d) + 0.08 * d)
            ctx.fill(Path(CGRect(x: px, y: band.minY, width: step + 0.5, height: band.height)), with: .color(c))
            px += step
        }
        ctx.stroke(Path(roundedRect: band, cornerRadius: 6), with: .color(.white.opacity(0.08)))

        // Lune levée.
        for (a, b) in model.moonUp {
            let r = CGRect(x: x(a), y: band.minY + 3, width: max(2, x(b) - x(a)), height: 6)
            ctx.fill(Path(roundedRect: r, cornerRadius: 3), with: .color(Theme.moon.opacity(0.7)))
        }

        // Indice photo.
        let pts = model.nightScores.filter { $0.0 >= t0 && $0.0 <= t1 }
        if pts.count > 1 {
            var line = Path()
            var area = Path()
            for (i, (t, s)) in pts.enumerated() {
                let p = CGPoint(x: x(t.addingTimeInterval(1800)), y: band.maxY - 4 - CGFloat(s / 100) * (band.height - 18))
                if i == 0 { line.move(to: p); area.move(to: CGPoint(x: p.x, y: band.maxY)); area.addLine(to: p) }
                else { line.addLine(to: p); area.addLine(to: p) }
            }
            if let last = pts.last { area.addLine(to: CGPoint(x: x(last.0.addingTimeInterval(1800)), y: band.maxY)) }
            let green = Color(red: 0.35, green: 0.85, blue: 0.55)
            ctx.fill(area, with: .color(green.opacity(0.18)))
            ctx.stroke(line, with: .color(green), lineWidth: 1.8)
        }

        // Heures.
        let cal = Calendar.current
        var h = cal.nextDate(after: t0, matching: DateComponents(minute: 0), matchingPolicy: .nextTime) ?? t0
        while h < t1 {
            let hour = cal.component(.hour, from: h)
            if hour % 2 == 0 {
                let xx = x(h)
                ctx.stroke(Path { $0.move(to: CGPoint(x: xx, y: band.maxY)); $0.addLine(to: CGPoint(x: xx, y: band.maxY + 3)) },
                           with: .color(.white.opacity(0.3)))
                ctx.draw(Text("\(hour) h").font(.system(size: 9.5)).foregroundColor(.white.opacity(0.5)),
                         at: CGPoint(x: xx, y: band.maxY + 9))
            }
            h = h.addingTimeInterval(3600)
        }
        // Coucher et lever du Soleil.
        if let n = model.night {
            ctx.draw(Text("☀︎ \(Fmt.time(n.start))").font(.system(size: 9.5)).foregroundColor(.white.opacity(0.6)),
                     at: CGPoint(x: x(n.start), y: 6))
            ctx.draw(Text("☀︎ \(Fmt.time(n.end))").font(.system(size: 9.5)).foregroundColor(.white.opacity(0.6)),
                     at: CGPoint(x: min(size.width - 22, x(n.end)), y: 6))
        }
        // Maintenant.
        if model.now > t0 && model.now < t1 {
            let xx = x(model.now)
            ctx.stroke(Path { $0.move(to: CGPoint(x: xx, y: band.minY)); $0.addLine(to: CGPoint(x: xx, y: band.maxY)) },
                       with: .color(.white), lineWidth: 1.2)
        }
    }
}
