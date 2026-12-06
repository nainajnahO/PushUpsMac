import AppKit
import Charts
import SwiftUI

// Your push-ups over time. The app keeps each set as it ends. This gathers the sets by day and by each rep's
// place in its set, and draws the Progress tab's dashboard from them.

/// A counted rep as the history keeps it: its times in its set and its grade. A type of its own rather than
/// `Rep`, so what's stored stays the same as the counter's working fields change. Its number is its place in
/// its set.
public struct SavedRep: Codable, Sendable, Equatable {
    /// Seconds from the set's first frame.
    public var descentTime: Double
    public var bottomTime: Double
    public var pushTime: Double
    public var lockoutTime: Double
    public var bottomOK: Bool
    public var topOK: Bool
    public var backOK: Bool

    /// Full range of motion.
    public var complete: Bool { bottomOK && topOK }
    /// "full", or what fell short of it, as ``Grade/reason``.
    public var reason: String { rangeReason(bottomOK: bottomOK, topOK: topOK) }

    /// The push-up time `metric` reports, as ``Rep/seconds(_:)``.
    public func seconds(_ metric: Metric) -> Double {
        lockoutTime - (metric == .moving ? pushTime : bottomTime)
    }

    /// The parts of the rep, seconds: going down, held at the bottom, and pushing back up.
    public var lowering: Double { bottomTime - descentTime }
    public var pause: Double { pushTime - bottomTime }
    public var pushing: Double { lockoutTime - pushTime }

    /// The same rep, `seconds` later: as it sits in a set that started that much earlier.
    func shifted(by seconds: Double) -> SavedRep {
        var rep = self
        rep.descentTime += seconds
        rep.bottomTime += seconds
        rep.pushTime += seconds
        rep.lockoutTime += seconds
        return rep
    }
}

extension SavedRep {
    public init(_ rep: Rep) {
        self.init(descentTime: rep.descentTime, bottomTime: rep.bottomTime, pushTime: rep.pushTime,
                  lockoutTime: rep.lockoutTime, bottomOK: rep.grade.bottomOK, topOK: rep.grade.topOK,
                  backOK: rep.grade.backOK)
    }
}

/// A set in the history: when it started, and its reps, at least one.
public struct PastSet: Sendable, Equatable {
    public var start: Date
    public var reps: [SavedRep]

    public init(start: Date, reps: [SavedRep]) {
        (self.start, self.reps) = (start, reps)
    }

    /// Sets that were one, joined: from the first one's start, each set's reps at their times from there.
    public static func merged(_ sets: [PastSet]) -> PastSet? {
        let sets = sets.sorted { $0.start < $1.start }
        guard let first = sets.first else { return nil }
        return PastSet(start: first.start, reps: sets.flatMap { set in
            set.reps.map { $0.shifted(by: set.start.timeIntervalSince(first.start)) }
        })
    }
}

/// The history gathered: day by day, week by week, by rep number, and the totals.
public struct Training: Sendable, Equatable {
    /// How long the parts of a rep took, seconds, averaged over some reps.
    public struct Tempo: Sendable, Equatable {
        public var lowering: Double
        public var pause: Double
        public var pushing: Double

        init(_ reps: [SavedRep]) {
            (lowering, pause, pushing) = (mean(reps.map(\.lowering)), mean(reps.map(\.pause)), mean(reps.map(\.pushing)))
        }
    }

    /// A day's sets.
    public struct Day: Sendable, Equatable {
        /// Its start, in the calendar's time zone.
        public var day: Date
        /// In the order they were done.
        public var sets: [PastSet]
        public var reps: Int
        /// Shares of the day's reps, 0–1.
        public var full: Double
        public var straight: Double
        /// The same two over the seven days up to and including this one, rep by rep: what the charts draw, as a
        /// single day's few sets swing too much to read a trend from.
        public var weekFull: Double
        public var weekStraight: Double
        /// Over the same seven days: the shares of reps that went down to the floor and back up, the two halves
        /// of full range, and how long each part of a rep took.
        public var weekToFloor: Double
        public var weekBackUp: Double
        public var weekTempo: Tempo
    }

    /// A calendar week with a set.
    public struct Week: Sendable, Equatable {
        /// Its start, in the calendar's time zone.
        public var start: Date
        public var sets: Int
        public var reps: Int
        /// The most reps in one of its sets.
        public var biggestSet: Int
    }

    /// The reps at one place in their sets, such as every set's rep 1, across the history.
    public struct Place: Sendable, Equatable {
        public var number: Int
        /// The sets that got this far.
        public var sets: Int
        public var full: Double
        public var straight: Double
        public var tempo: Tempo
        /// The rest at the top before this rep, seconds; none before rep 1. The middle value over the sets rather
        /// than the mean: a merged set counts the time between the sets it joined as one rest, which would drag a
        /// mean far off.
        public var rest: Double?
    }

    public var calendar: Calendar
    /// Oldest first.
    public var days: [Day]
    /// Oldest first.
    public var weeks: [Week]
    /// Rep 1 on, as far as ``fewestSets`` sets got: past that one or two long sets would swing the line.
    public var places: [Place]
    /// A tenth of the sets, and at least three, or every set while there are fewer.
    public var fewestSets: Int
    public var reps: Int
    /// The most reps in one set.
    public var biggestSet: Int
    /// Reps in the calendar week of `now`, and in the week before.
    public var weekReps: Int
    public var lastWeekReps: Int
    /// Days in a row with a set, up to today, or up to yesterday before today's first set.
    public var streak: Int
    /// The shares of the reps over the last seven days, today included: nil without a set in them.
    public var recentFull: Double?
    public var recentStraight: Double?
    /// What the day-by-day charts span: at least the last four weeks, to the end of today.
    public var span: ClosedRange<Date>
    /// What the week-by-week charts span: at least the last twelve weeks, to the end of this one.
    public var weekSpan: ClosedRange<Date>

    /// The history `sets`, as of `now`.
    public init(_ sets: [PastSet], now: Date = .now, calendar: Calendar = .current) {
        self.calendar = calendar
        let byDay = Dictionary(grouping: sets) { calendar.startOfDay(for: $0.start) }
        /// The reps of the seven days up to and including `day`.
        func week(to day: Date) -> [SavedRep] {
            (0..<7).flatMap { byDay[calendar.date(byAdding: .day, value: -$0, to: day)!]?.flatMap(\.reps) ?? [] }
        }
        days = byDay.keys.sorted().map { day in
            let sets = byDay[day]!.sorted { $0.start < $1.start }
            let reps = sets.flatMap(\.reps), week = week(to: day)
            return Day(day: day, sets: sets, reps: reps.count, full: share(reps, \.complete),
                       straight: share(reps, \.backOK), weekFull: share(week, \.complete),
                       weekStraight: share(week, \.backOK), weekToFloor: share(week, \.bottomOK),
                       weekBackUp: share(week, \.topOK), weekTempo: Tempo(week))
        }
        biggestSet = sets.map(\.reps.count).max() ?? 0
        let fewest = max(min(3, sets.count), sets.count / 10)
        fewestSets = fewest
        places = (0..<biggestSet).map { i in
            let reps = sets.compactMap { $0.reps.indices.contains(i) ? $0.reps[i] : nil }
            let rests = i == 0 ? [] : sets.compactMap { set in
                set.reps.indices.contains(i) ? set.reps[i].descentTime - set.reps[i - 1].lockoutTime : nil
            }
            return Place(number: i + 1, sets: reps.count, full: share(reps, \.complete), straight: share(reps, \.backOK),
                         tempo: Tempo(reps),
                         rest: rests.isEmpty ? nil : median(rests))
        }
        .prefix { $0.sets >= fewest }
        reps = sets.reduce(0) { $0 + $1.reps.count }
        let byWeek = Dictionary(grouping: sets) { calendar.dateInterval(of: .weekOfYear, for: $0.start)!.start }
        weeks = byWeek.keys.sorted().map { start in
            let sets = byWeek[start]!
            return Week(start: start, sets: sets.count, reps: sets.reduce(0) { $0 + $1.reps.count },
                        biggestSet: sets.map(\.reps.count).max()!)
        }
        let thisWeek = calendar.dateInterval(of: .weekOfYear, for: now)!.start
        let lastWeek = calendar.date(byAdding: .weekOfYear, value: -1, to: thisWeek)!
        weekReps = weeks.first { $0.start == thisWeek }?.reps ?? 0
        lastWeekReps = weeks.first { $0.start == lastWeek }?.reps ?? 0
        let twelveWeeksAgo = calendar.date(byAdding: .weekOfYear, value: -11, to: thisWeek)!
        weekSpan = min(weeks.first?.start ?? thisWeek, twelveWeeksAgo)...calendar.date(byAdding: .weekOfYear, value: 1, to: thisWeek)!
        let today = calendar.startOfDay(for: now)
        let recent = week(to: today)
        (recentFull, recentStraight) = recent.isEmpty ? (nil, nil) : (share(recent, \.complete), share(recent, \.backOK))
        let fourWeeksAgo = calendar.date(byAdding: .day, value: -27, to: today)!
        span = min(days.first?.day ?? today, fourWeeksAgo)...calendar.date(byAdding: .day, value: 1, to: today)!
        var day = today
        if byDay[day] == nil { day = calendar.date(byAdding: .day, value: -1, to: day)! }
        var streak = 0
        while byDay[day] != nil {
            streak += 1
            day = calendar.date(byAdding: .day, value: -1, to: day)!
        }
        self.streak = streak
    }
}

/// The share of `reps` that passed, 0–1.
private func share(_ reps: [SavedRep], _ passed: KeyPath<SavedRep, Bool>) -> Double {
    Double(reps.count { $0[keyPath: passed] }) / Double(reps.count)
}

/// The middle of some values, or the mean of the middle two: the standard library has no median.
private func median(_ values: [Double]) -> Double {
    let sorted = values.sorted(), middle = sorted.count / 2
    return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
}

/// The Progress tab's dashboard: this week and the figures beside it, then day by day, week by week, and rep by
/// rep within a set. Hovering a chart shows the day, week or rep under the pointer, in every chart of its section.
public struct TrainingView: View {
    let training: Training
    @State private var hoveredDay: Date?
    @State private var hoveredWeek: Date?
    @State private var hoveredRep: Int?

    public init(training: Training) {
        self.training = training
    }

    public var body: some View {
        if training.days.isEmpty {
            ContentUnavailableView("No Sets Yet", systemImage: "chart.bar",
                                   description: Text("Count a set with the camera, and it shows up here once the camera is off."))
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    header
                    VStack(alignment: .leading, spacing: 12) {
                        section("Day by Day", "Form and times are averaged over the seven days up to each day.")
                        GroupBox("Push-ups per day") { volumeChart }
                        HStack(alignment: .top, spacing: 12) {
                            GroupBox("Form, % of reps") { formByDay }
                            GroupBox("Reps falling short, % of reps") { shortByDay }
                        }
                        HStack(alignment: .top, spacing: 12) {
                            GroupBox("Tempo, in seconds") { tempoByDay }
                            GroupBox("Sets by time of day, sized by push-ups") { timeOfDay }
                        }
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        section("Week by Week", "The last twelve weeks, or back to your first set.")
                        HStack(alignment: .top, spacing: 12) {
                            GroupBox("Push-ups per week") { weeklyChart }
                            GroupBox("Biggest set per week") { biggestSetChart }
                        }
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        section("Within a Set", "Each rep number across your sets, as far as \(training.fewestSets) or more sets got.")
                        HStack(alignment: .top, spacing: 12) {
                            GroupBox("Form by rep number, % of reps") { formByPlace }
                            GroupBox("Tempo by rep number, in seconds") { tempoByPlace }
                        }
                        GroupBox("Rest at the top before each rep, in seconds") { restByPlace }
                    }
                }
                .padding(24)
            }
        }
    }

    // MARK: Figures

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 40) {
            VStack(alignment: .leading, spacing: 2) {
                Text("This week").font(.subheadline).foregroundStyle(.secondary)
                Text(training.weekReps, format: .number).font(.system(size: 52, weight: .semibold))
                Text("\(training.lastWeekReps.formatted()) last week").font(.subheadline).foregroundStyle(.secondary)
            }
            figure("Days in a row", training.streak.formatted())
            figure("Full range", percent(training.recentFull), "last 7 days")
            figure("Straight back", percent(training.recentStraight), "last 7 days")
            figure("Biggest set", training.biggestSet.formatted())
            figure("All push-ups", training.reps.formatted())
            Spacer(minLength: 0)
        }
    }

    private func figure(_ title: String, _ value: String, _ note: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.subheadline).foregroundStyle(.secondary)
            Text(value).font(.title.weight(.semibold))
            if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
        }
    }

    private func section(_ title: String, _ note: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.title3.weight(.semibold))
            Text(note).font(.callout).foregroundStyle(.secondary)
        }
    }

    // MARK: Day by day

    /// The day under the pointer, if it had a set.
    private var hovered: Training.Day? {
        hoveredDay.flatMap { hovered in training.days.first { training.calendar.isDate($0.day, inSameDayAs: hovered) } }
    }

    private var volumeChart: some View {
        Chart {
            ForEach(training.days, id: \.day) { day in
                // A part per set, stacked in the order they were done: the first at the bottom.
                ForEach(Array(day.sets.enumerated()), id: \.offset) { index, set in
                    BarMark(x: .value("Day", day.day, unit: .day), y: .value("Push-ups", set.reps.count), width: .ratio(0.6))
                        .foregroundStyle(Color.seriesOne)
                        .clipShape(SetPart(gapBelow: index > 0, roundedTop: index == day.sets.count - 1))
                        .opacity(hovered == nil || hovered?.day == day.day ? 1 : 0.35)
                }
            }
            if let day = hovered {
                pointer(at: day.day).annotation(position: .top, spacing: 4, overflowResolution: .init(x: .fit(to: .plot), y: .fit(to: .plot))) {
                    tooltip("\(dayTitle(day.day))",
                            [(nil, "^[\(day.reps) push-up](inflect: true) in ^[\(day.sets.count) set](inflect: true)")]
                            + (day.sets.count > 1 ? [(nil, "\(day.sets.map { String($0.reps.count) }.joined(separator: " + "))")] : []))
                }
            }
        }
        .modifier(DateAxes(span: training.span))
        .chartXSelection(value: $hoveredDay)
        .frame(height: 200)
    }

    private var formByDay: some View {
        Chart {
            ForEach(training.days, id: \.day) { day in
                formLines(.value("Day", day.day, unit: .day), full: day.weekFull, straight: day.weekStraight)
            }
            if let day = hovered {
                pointer(at: day.day).annotation(position: .top, spacing: 4, overflowResolution: .init(x: .fit(to: .plot), y: .fit(to: .plot))) {
                    tooltip("\(dayTitle(day.day))", [
                        (.seriesOne, "\(percent(day.weekFull)) full range"),
                        (.seriesTwo, "\(percent(day.weekStraight)) straight back"),
                    ])
                }
            }
        }
        .modifier(FormAxes())
        .modifier(DateAxes(span: training.span))
        .chartXSelection(value: $hoveredDay)
        .frame(height: 180)
    }

    private var tempoByDay: some View {
        Chart {
            ForEach(training.days, id: \.day) { day in
                tempoLines(.value("Day", day.day, unit: .day), day.weekTempo)
            }
            if let day = hovered {
                pointer(at: day.day).annotation(position: .top, spacing: 4, overflowResolution: .init(x: .fit(to: .plot), y: .fit(to: .plot))) {
                    tooltip("\(dayTitle(day.day))", tempoTooltip(day.weekTempo))
                }
            }
        }
        .modifier(TempoAxes())
        .modifier(DateAxes(span: training.span))
        .chartXSelection(value: $hoveredDay)
        .frame(height: 180)
    }

    private var shortByDay: some View {
        Chart {
            ForEach(training.days, id: \.day) { day in
                let x = PlottableValue.value("Day", day.day, unit: .day)
                LineMark(x: x, y: .value("%", 100 * (1 - day.weekToFloor)), series: .value("Short", "Not to the floor"))
                    .trend(.seriesOne)
                LineMark(x: x, y: .value("%", 100 * (1 - day.weekBackUp)), series: .value("Short", "Not back up"))
                    .trend(.seriesTwo)
            }
            if let day = hovered {
                pointer(at: day.day).annotation(position: .top, spacing: 4, overflowResolution: .init(x: .fit(to: .plot), y: .fit(to: .plot))) {
                    tooltip("\(dayTitle(day.day))", [
                        (.seriesOne, "\(percent(1 - day.weekToFloor)) not to the floor"),
                        (.seriesTwo, "\(percent(1 - day.weekBackUp)) not back up"),
                    ])
                }
            }
        }
        .modifier(PercentAxes())
        .legend(["Not to the floor": .seriesOne, "Not back up": .seriesTwo])
        .modifier(DateAxes(span: training.span))
        .chartXSelection(value: $hoveredDay)
        .frame(height: 180)
    }

    /// A dot per set at its day and the time it started, from midnight at the bottom to midnight at the top, its
    /// area by its push-ups.
    private var timeOfDay: some View {
        Chart {
            ForEach(training.days, id: \.day) { day in
                ForEach(day.sets, id: \.start) { set in
                    PointMark(x: .value("Day", day.day, unit: .day), y: .value("Time", hours(set.start, from: day.day)))
                        .symbolSize(max(50, 15 * CGFloat(set.reps.count)))
                        .foregroundStyle(Color.seriesOne)
                        .opacity(hovered == nil || hovered?.day == day.day ? 1 : 0.35)
                }
            }
            if let day = hovered {
                pointer(at: day.day).annotation(position: .top, spacing: 4, overflowResolution: .init(x: .fit(to: .plot), y: .fit(to: .plot))) {
                    tooltip("\(dayTitle(day.day))", day.sets.indices.map { setLine(day.sets, $0) })
                }
            }
        }
        .modifier(DateAxes(span: training.span))
        .chartYScale(domain: 0...24)
        .chartYAxis {
            AxisMarks(values: [0, 6, 12, 18, 24]) { value in
                AxisGridLine(stroke: .hairline)
                AxisValueLabel {
                    if let hours = value.as(Double.self) {
                        Text(training.calendar.startOfDay(for: .now).addingTimeInterval(hours * 3600),
                             format: .dateTime.hour().minute())
                    }
                }
            }
        }
        .chartXSelection(value: $hoveredDay)
        .frame(height: 200)
    }

    /// Hours from `day`'s start to `date`.
    private func hours(_ date: Date, from day: Date) -> Double {
        date.timeIntervalSince(day) / 3600
    }

    /// A set's line in the time-of-day tooltip: when it started and its push-ups, and after the first, the rest
    /// since the set before it ended.
    private func setLine(_ sets: [PastSet], _ index: Int) -> (color: Color?, text: LocalizedStringKey) {
        let set = sets[index]
        let start = set.start.formatted(date: .omitted, time: .shortened)
        guard index > 0 else { return (nil, "\(start): ^[\(set.reps.count) push-up](inflect: true)") }
        let before = sets[index - 1]
        let rest = Duration.seconds(set.start.timeIntervalSince(before.start) - (before.reps.last?.lockoutTime ?? 0))
            .formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 2))
        return (nil, "\(start): ^[\(set.reps.count) push-up](inflect: true), \(rest) after the set before")
    }

    // MARK: Week by week

    /// The week under the pointer, if it had a set.
    private var hoveredWeekEntry: Training.Week? {
        hoveredWeek.flatMap { hovered in
            let start = training.calendar.dateInterval(of: .weekOfYear, for: hovered)?.start
            return training.weeks.first { $0.start == start }
        }
    }

    private var weeklyChart: some View {
        Chart {
            ForEach(training.weeks, id: \.start) { week in
                BarMark(x: .value("Week", week.start, unit: .weekOfYear), y: .value("Push-ups", week.reps), width: .ratio(0.6))
                    .foregroundStyle(Color.seriesOne)
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4))
                    .opacity(hoveredWeekEntry == nil || hoveredWeekEntry?.start == week.start ? 1 : 0.35)
            }
            if let week = hoveredWeekEntry {
                pointer(at: week.start, unit: .weekOfYear).annotation(position: .top, spacing: 4, overflowResolution: .init(x: .fit(to: .plot), y: .fit(to: .plot))) {
                    tooltip("Week of \(week.start.formatted(.dateTime.day().month(.abbreviated)))", [
                        (nil, "^[\(week.reps) push-up](inflect: true) in ^[\(week.sets) set](inflect: true)"),
                    ])
                }
            }
        }
        .modifier(DateAxes(span: training.weekSpan, weeks: 4))
        .chartXSelection(value: $hoveredWeek)
        .frame(height: 180)
    }

    private var biggestSetChart: some View {
        Chart {
            ForEach(training.weeks, id: \.start) { week in
                LineMark(x: .value("Week", week.start, unit: .weekOfYear), y: .value("Push-ups", week.biggestSet))
                    .trend(.seriesOne)
                PointMark(x: .value("Week", week.start, unit: .weekOfYear), y: .value("Push-ups", week.biggestSet))
                    .foregroundStyle(Color.seriesOne)
                    .symbolSize(50)
            }
            if let week = hoveredWeekEntry {
                pointer(at: week.start, unit: .weekOfYear).annotation(position: .top, spacing: 4, overflowResolution: .init(x: .fit(to: .plot), y: .fit(to: .plot))) {
                    tooltip("Week of \(week.start.formatted(.dateTime.day().month(.abbreviated)))", [
                        (nil, "Biggest set: ^[\(week.biggestSet) push-up](inflect: true)"),
                    ])
                }
            }
        }
        .modifier(DateAxes(span: training.weekSpan, weeks: 4))
        .chartXSelection(value: $hoveredWeek)
        .frame(height: 180)
    }

    // MARK: Within a set

    /// The rep number under the pointer, if it's charted.
    private var hoveredPlace: Training.Place? {
        hoveredRep.flatMap { hovered in training.places.first { $0.number == hovered } }
    }

    private var repDomain: ClosedRange<Int> { 1...max(training.places.count, 2) }

    private var formByPlace: some View {
        Chart {
            ForEach(training.places, id: \.number) { place in
                formLines(.value("Rep", place.number), full: place.full, straight: place.straight)
            }
            if let place = hoveredPlace {
                pointer(at: place.number).annotation(position: .top, spacing: 4, overflowResolution: .init(x: .fit(to: .plot), y: .fit(to: .plot))) {
                    tooltip("Rep \(place.number), in ^[\(place.sets) set](inflect: true)", [
                        (.seriesOne, "\(percent(place.full)) full range"),
                        (.seriesTwo, "\(percent(place.straight)) straight back"),
                    ])
                }
            }
        }
        .modifier(FormAxes())
        .modifier(RepAxes(domain: repDomain))
        .chartXSelection(value: $hoveredRep)
        .frame(height: 180)
    }

    private var tempoByPlace: some View {
        Chart {
            ForEach(training.places, id: \.number) { place in
                tempoLines(.value("Rep", place.number), place.tempo)
            }
            if let place = hoveredPlace {
                pointer(at: place.number).annotation(position: .top, spacing: 4, overflowResolution: .init(x: .fit(to: .plot), y: .fit(to: .plot))) {
                    tooltip("Rep \(place.number), in ^[\(place.sets) set](inflect: true)", tempoTooltip(place.tempo))
                }
            }
        }
        .modifier(TempoAxes())
        .modifier(RepAxes(domain: repDomain))
        .chartXSelection(value: $hoveredRep)
        .frame(height: 180)
    }

    private var restByPlace: some View {
        Chart {
            ForEach(training.places, id: \.number) { place in
                if let rest = place.rest {
                    LineMark(x: .value("Rep", place.number), y: .value("Seconds", rest))
                        .trend(.seriesOne)
                }
            }
            if let place = hoveredPlace, let rest = place.rest {
                pointer(at: place.number).annotation(position: .top, spacing: 4, overflowResolution: .init(x: .fit(to: .plot), y: .fit(to: .plot))) {
                    tooltip("Rep \(place.number), in ^[\(place.sets) set](inflect: true)", [(nil, "\(seconds(rest))")])
                }
            }
        }
        .modifier(RepAxes(domain: repDomain))
        .chartYAxis { AxisMarks { _ in AxisGridLine(stroke: .hairline); AxisValueLabel() } }
        .chartXSelection(value: $hoveredRep)
        .frame(height: 180)
    }

    // MARK: Marks

    /// Full range and straight back at `x`, each a point on its own line.
    @ChartContentBuilder
    private func formLines<X: Plottable>(_ x: PlottableValue<X>, full: Double, straight: Double) -> some ChartContent {
        LineMark(x: x, y: .value("%", 100 * full), series: .value("Grade", "Full range"))
            .trend(.seriesOne)
        LineMark(x: x, y: .value("%", 100 * straight), series: .value("Grade", "Straight back"))
            .trend(.seriesTwo)
    }

    /// The parts of a rep at `x`, each a point on its own line.
    @ChartContentBuilder
    private func tempoLines<X: Plottable>(_ x: PlottableValue<X>, _ tempo: Training.Tempo) -> some ChartContent {
        LineMark(x: x, y: .value("Seconds", tempo.lowering), series: .value("Part", "Lowering"))
            .trend(.seriesOne)
        LineMark(x: x, y: .value("Seconds", tempo.pause), series: .value("Part", "Pause at the bottom"))
            .trend(.seriesTwo)
        LineMark(x: x, y: .value("Seconds", tempo.pushing), series: .value("Part", "Pushing up"))
            .trend(.seriesThree)
    }

    private func tempoTooltip(_ tempo: Training.Tempo) -> [(color: Color?, text: LocalizedStringKey)] {
        [
            (.seriesOne, "\(seconds(tempo.lowering)) lowering"),
            (.seriesTwo, "\(seconds(tempo.pause)) pause at the bottom"),
            (.seriesThree, "\(seconds(tempo.pushing)) pushing up"),
        ]
    }

    /// The line under the pointer, in a day's or a week's column, or a rep's.
    private func pointer(at date: Date, unit: Calendar.Component = .day) -> some ChartContent {
        RuleMark(x: .value("Day", date, unit: unit)).foregroundStyle(Color.secondary.opacity(0.5)).lineStyle(.hairline)
    }

    private func pointer(at rep: Int) -> some ChartContent {
        RuleMark(x: .value("Rep", rep)).foregroundStyle(Color.secondary.opacity(0.5)).lineStyle(.hairline)
    }

    /// What's under the pointer: a title, and a line a value, each beside its series' colour if the chart has two.
    private func tooltip(_ title: LocalizedStringKey, _ lines: [(color: Color?, text: LocalizedStringKey)]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption.weight(.semibold))
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                HStack(spacing: 6) {
                    if let color = line.color { Circle().fill(color).frame(width: 8, height: 8) }
                    Text(line.text).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
    }
}

/// "Sun 6 Dec", a tooltip's title.
private func dayTitle(_ day: Date) -> String {
    day.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
}

/// "78%"; a dash without a value.
private func percent(_ share: Double?) -> String {
    share.map { $0.formatted(.percent.precision(.fractionLength(0))) } ?? "—"
}

/// "0.96 s", with the reader's decimal separator.
private func seconds(_ value: Double) -> String {
    value.formatted(.number.precision(.fractionLength(2))) + " s"
}

extension StrokeStyle {
    /// Gridlines and the pointer: a solid hairline.
    fileprivate static let hairline = StrokeStyle(lineWidth: 0.5)
}

extension LineMark {
    /// A trend line: 2 pt, rounded, eased between points without overshooting them.
    fileprivate func trend(_ color: Color) -> some ChartContent {
        foregroundStyle(color)
            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            .interpolationMethod(.monotone)
    }
}

/// One set's part of a day's bar. Swift Charts stacks bars flush, and its stacking methods have no spacing, so
/// each part after the first leaves a gap of 2 pt below it, or a third of its height if it's that short, so a set
/// of a rep or two still shows. The top part, the bar's end, has rounded corners.
private struct SetPart: Shape {
    let gapBelow: Bool
    let roundedTop: Bool

    func path(in rect: CGRect) -> Path {
        var rect = rect
        if gapBelow { rect.size.height -= min(2, rect.height / 3) }
        let radius: CGFloat = roundedTop ? 4 : 0
        return UnevenRoundedRectangle(topLeadingRadius: radius, topTrailingRadius: radius).path(in: rect)
    }
}

/// A day-by-day or week-by-week chart's span, and a date along the bottom every `weeks` weeks.
private struct DateAxes: ViewModifier {
    let span: ClosedRange<Date>
    var weeks = 1

    func body(content: Content) -> some View {
        content
            .chartXScale(domain: span)
            .chartXAxis {
                AxisMarks(values: .stride(by: .weekOfYear, count: weeks)) { _ in
                    AxisGridLine(stroke: .hairline)
                    AxisValueLabel(format: .dateTime.day().month(.abbreviated))
                }
            }
    }
}

/// A within-a-set chart's rep numbers along the bottom.
private struct RepAxes: ViewModifier {
    let domain: ClosedRange<Int>

    func body(content: Content) -> some View {
        content
            .chartXScale(domain: domain)
            .chartXAxis { AxisMarks { _ in AxisGridLine(stroke: .hairline); AxisValueLabel() } }
    }
}

/// A chart of shares of reps: 0–100 %.
private struct PercentAxes: ViewModifier {
    func body(content: Content) -> some View {
        content
            .chartYScale(domain: 0...100)
            .chartYAxis {
                AxisMarks(values: [0, 25, 50, 75, 100]) { value in
                    AxisGridLine(stroke: .hairline)
                    AxisValueLabel { Text("\(value.as(Int.self) ?? 0)%") }
                }
            }
    }
}

/// A form chart: 0–100 %, and its two lines named above it.
private struct FormAxes: ViewModifier {
    func body(content: Content) -> some View {
        content
            .modifier(PercentAxes())
            .legend(["Full range": .seriesOne, "Straight back": .seriesTwo])
    }
}

/// A tempo chart: seconds from zero, and the parts of a rep named above it.
private struct TempoAxes: ViewModifier {
    func body(content: Content) -> some View {
        content
            .chartYAxis { AxisMarks { _ in AxisGridLine(stroke: .hairline); AxisValueLabel() } }
            .legend(["Lowering": .seriesOne, "Pause at the bottom": .seriesTwo, "Pushing up": .seriesThree])
    }
}

extension View {
    /// A chart's lines named above it, each beside its colour.
    fileprivate func legend(_ series: KeyValuePairs<String, Color>) -> some View {
        chartForegroundStyleScale(series).chartLegend(position: .top, alignment: .leading)
    }
}

extension Color {
    /// The dashboard's series: the first three slots of the categorical palette in the dataviz guidelines, each
    /// stepped for light and dark, and checked there for colour-blind separation and contrast on both. The third
    /// is under 3:1 on a light background, so every chart with it gives its values in the tooltip as well.
    fileprivate static let seriesOne = appearance(light: 0x2a78d6, dark: 0x3987e5)
    fileprivate static let seriesTwo = appearance(light: 0xeb6834, dark: 0xd95926)
    fileprivate static let seriesThree = appearance(light: 0x00b894, dark: 0x00a888)

    private static func appearance(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(hex >> 16 & 0xff) / 255, green: CGFloat(hex >> 8 & 0xff) / 255,
                           blue: CGFloat(hex & 0xff) / 255, alpha: 1)
        })
    }
}
