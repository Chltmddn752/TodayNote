import Foundation
import SwiftUI

enum StatsPeriod: String, CaseIterable {
    case week, month, all

    var label: String {
        switch self {
        case .week: return "7일"
        case .month: return "이번 달"
        case .all: return "전체"
        }
    }
}

struct StatsSnapshot {
    var total = 0
    var done = 0
    var streak = 0
    var perCategory: [String: (total: Int, done: Int)] = [:]
    var heatmap: [(iso: String, day: Int, done: Int, total: Int)] = []

    var rate: Int {
        total > 0 ? Int((Double(done) / Double(total) * 100).rounded()) : 0
    }
}

enum StatsCalculator {
    static func snapshot(data: TodayNoteData, period: StatsPeriod, today: String) -> StatsSnapshot {
        var snap = StatsSnapshot()

        // 기간별 날짜 목록
        var range: [String] = []
        let cal = Calendar.current
        switch period {
        case .week:
            for i in stride(from: 6, through: 0, by: -1) {
                range.append(TodayNoteDate.addDays(today, -i))
            }
        case .month:
            let ym = TodayNoteDate.yearMonth(today)
            var comps = DateComponents()
            comps.year = ym.year
            comps.month = ym.month
            comps.day = 1
            let first = cal.date(from: comps) ?? Date()
            let days = cal.range(of: .day, in: .month, for: first)?.count ?? 30
            for d in 1...days {
                range.append(String(format: "%04d-%02d-%02d", ym.year, ym.month, d))
            }
        case .all:
            var dates = Set(data.todos.filter { !$0.deleted }.map { $0.date })
            dates.insert(today)
            range = dates.sorted()
        }

        for iso in range {
            for item in data.items(on: iso) {
                snap.total += 1
                if item.done { snap.done += 1 }
                var entry = snap.perCategory[item.catId] ?? (total: 0, done: 0)
                entry.total += 1
                if item.done { entry.done += 1 }
                snap.perCategory[item.catId] = entry
            }
        }

        // 연속 달성 (오늘 아직 안 했어도 어제까지 이어지는 기록은 센다)
        var streak = 0
        for i in 0..<60 {
            let iso = TodayNoteDate.addDays(today, -i)
            let hasDone = data.items(on: iso).contains { $0.done }
            if hasDone {
                streak += 1
            } else if i > 0 {
                break
            }
        }
        snap.streak = streak

        // 최근 28일 히트맵
        for i in stride(from: 27, through: 0, by: -1) {
            let iso = TodayNoteDate.addDays(today, -i)
            let list = data.items(on: iso)
            let doneCount = list.filter { $0.done }.count
            snap.heatmap.append((iso: iso, day: TodayNoteDate.yearMonth(iso).day, done: doneCount, total: list.count))
        }
        return snap
    }
}

struct StatsTabView: View {
    @Environment(AppState.self) private var app
    @State private var period: StatsPeriod = .week

    var body: some View {
        let today = TodayNoteDate.todayISO()
        let snap = StatsCalculator.snapshot(data: app.data, period: period, today: today)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                    .padding(.bottom, 14)
                kpiStrip(snap)
                    .padding(.bottom, 22)
                categoryBars(snap)
                    .padding(.bottom, 22)
                heatmap(snap)
                Color.clear.frame(height: 24)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
        }
        .background(TN.bg)
    }

    private var header: some View {
        HStack(alignment: .center) {
            Text("통계")
                .font(app.font(18, .bold))
                .foregroundStyle(TN.ink)
            Spacer()
            HStack(spacing: 4) {
                ForEach(StatsPeriod.allCases, id: \.self) { p in
                    Button {
                        withAnimation(.easeOut(duration: 0.16)) { period = p }
                        Haptic.light()
                    } label: {
                        Text(p.label)
                            .font(app.font(12.5, p == period ? .bold : .medium))
                            .foregroundStyle(p == period ? TN.ink : TN.muted)
                            .padding(.horizontal, 10)
                            .frame(height: 28)
                            .background(p == period ? TN.bgSoft : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func kpiStrip(_ snap: StatsSnapshot) -> some View {
        HStack(alignment: .top, spacing: 0) {
            kpi(value: "\(snap.rate)%", label: "달성률")
            kpi(value: "\(snap.done)", label: "완료")
            kpi(value: "\(snap.streak)일", label: "연속 달성")
        }
    }

    private func kpi(value: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(app.font(24, .bold))
                .foregroundStyle(TN.ink)
                .contentTransition(.numericText())
                .monospacedDigit()
            Text(label)
                .font(app.font(12))
                .foregroundStyle(TN.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func categoryBars(_ snap: StatsSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("목표별")
                .font(app.font(12.5, .semibold))
                .foregroundStyle(TN.muted)
            ForEach(app.data.activeCategories) { cat in
                let entry = snap.perCategory[cat.id] ?? (total: 0, done: 0)
                let pct = entry.total > 0 ? Double(entry.done) / Double(entry.total) : 0
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(cat.name)
                            .font(app.font(13, .semibold))
                            .foregroundStyle(TN.ink)
                        Spacer()
                        Text(verbatim: "\(entry.done)/\(entry.total)")
                            .font(app.font(12.5, .medium))
                            .foregroundStyle(TN.muted)
                            .monospacedDigit()
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(TN.bgSoft)
                            Capsule()
                                .fill(Color(hex: cat.color))
                                .frame(width: max(geo.size.width * CGFloat(pct), pct > 0 ? 6 : 0))
                        }
                    }
                    .frame(height: 6)
                }
            }
        }
    }

    private func heatmap(_ snap: StatsSnapshot) -> some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 5), count: 7)
        return VStack(alignment: .leading, spacing: 8) {
            Text("최근 28일")
                .font(app.font(12.5, .semibold))
                .foregroundStyle(TN.muted)
            LazyVGrid(columns: columns, spacing: 5) {
                ForEach(Array(snap.heatmap.indices), id: \.self) { idx in
                    let cell = snap.heatmap[idx]
                    let level = heatLevel(cell)
                    Text(verbatim: "\(cell.day)")
                        .font(app.font(11, level >= 2 ? .bold : .medium))
                        .foregroundStyle(level == 0 ? TN.faint : (level == 1 ? TN.primary : Color.white))
                        .frame(maxWidth: .infinity)
                        .aspectRatio(1, contentMode: .fit)
                        .background(heatColor(level), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
            }
        }
    }

    private func heatLevel(_ cell: (iso: String, day: Int, done: Int, total: Int)) -> Int {
        if cell.done == 0 || cell.total == 0 { return 0 }
        let ratio = Double(cell.done) / Double(cell.total)
        if ratio >= 1 { return 3 }
        if ratio >= 0.5 { return 2 }
        return 1
    }

    private func heatColor(_ level: Int) -> Color {
        switch level {
        case 1: return TN.primary.opacity(0.2)
        case 2: return TN.primary.opacity(0.48)
        case 3: return TN.primary
        default: return TN.bgSoft
        }
    }
}
