import AppIntents
import SwiftUI
import WidgetKit

enum WidgetDetail: String, AppEnum {
    case time, health, condition, cycles

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Detail"
    static var caseDisplayRepresentations: [WidgetDetail: DisplayRepresentation] = [
        .time: "Time estimate", .health: "Battery health", .condition: "Condition", .cycles: "Cycle count"
    ]
}

struct WidgetOptions: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Wattch"
    static var description = IntentDescription("Choose the detail shown beside the battery level.")

    @Parameter(title: "Detail", default: .time)
    var detail: WidgetDetail
}

struct Entry: TimelineEntry {
    let date: Date
    let battery: Battery?
    var details: Details?
    var detail: WidgetDetail = .time
    var stale = false

    var detailValue: (value: String, label: String)? {
        switch detail {
        case .time:
            guard let battery, battery.minutes != nil else { return nil }
            return (battery.duration, battery.estimateLabel)
        case .health:
            return details?.capacityPercent.map { ("\($0)%", "Health") }
        case .condition:
            return details?.condition.map { ($0, "Condition") }
        case .cycles:
            return details?.cycleCount.map { ($0.formatted(), "Cycles") }
        }
    }
}

struct Provider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> Entry {
        Entry(date: Date(), battery: Battery(current: 72, maximum: 100, onAC: false,
              charging: false, charged: false, emptyMinutes: 320, fullMinutes: nil))
    }

    func snapshot(for configuration: WidgetOptions, in context: Context) async -> Entry {
        if context.isPreview {
            var entry = placeholder(in: context)
            entry.detail = configuration.detail
            return entry
        }
        return read(configuration)
    }

    func timeline(for configuration: WidgetOptions, in context: Context) async -> Timeline<Entry> {
        let entry = read(configuration)
        let stale = Entry(date: entry.date.addingTimeInterval(1800), battery: nil, stale: true)
        return Timeline(entries: [entry, stale], policy: .after(entry.date.addingTimeInterval(900)))
    }

    private func read(_ configuration: WidgetOptions) -> Entry {
        let detail = configuration.detail
        let reading = Reader.snapshot(includeFlow: false, includeDetails: detail != .time)
        return Entry(date: Date(), battery: reading.battery, details: reading.details, detail: detail)
    }
}

struct BatteryWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    let entry: Entry

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let battery = entry.battery {
                HStack(spacing: 6) {
                    Image(systemName: battery.symbol)
                    Text(battery.state.rawValue).font(.subheadline.weight(.medium))
                }
                Spacer(minLength: 0)
                HStack(alignment: .firstTextBaseline) {
                    Text(battery.level).font(.system(size: 39, weight: .medium))
                    if family == .systemMedium, let detail = entry.detailValue {
                        Spacer()
                        VStack(alignment: .trailing, spacing: 1) {
                            Text(detail.value).font(.system(size: 25, weight: .medium))
                            Text(detail.label).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                if let percent = battery.percent {
                    ProgressView(value: Double(percent), total: 100)
                        .progressViewStyle(.linear)
                        .tint(contrast == .increased ? Color.primary :
                                scheme == .dark ? Color(red: 0.36, green: 0.89, blue: 0.81) :
                                Color(red: 0, green: 0.39, blue: 0.36))
                }
                Spacer(minLength: 0)
                HStack(spacing: 4) {
                    Image(systemName: "clock")
                    Text("As of")
                    Text(entry.date, style: .time)
                }.font(.caption).foregroundStyle(.secondary)
            } else {
                Image(systemName: "battery.0percent").font(.title2)
                Text(entry.stale ? "Reading expired" : "Battery unavailable").font(.headline).lineLimit(2)
                Text("Open Wattch").font(.caption)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .accessibilityElement(children: .combine)
        .containerBackground(for: .widget) { Color(nsColor: .windowBackgroundColor) }
    }
}

@main
struct WattchWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "WattchBattery", intent: WidgetOptions.self, provider: Provider()) { entry in
            BatteryWidgetView(entry: entry)
        }
        .configurationDisplayName("Wattch")
        .description("Battery level at last refresh, plus a detail you choose. Open Wattch for current readings.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
