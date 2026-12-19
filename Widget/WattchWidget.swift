import SwiftUI
import WidgetKit

struct Entry: TimelineEntry {
    let date: Date
    let battery: Battery?
    var stale = false
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Entry {
        Entry(date: Date(), battery: Battery(current: 72, maximum: 100, onAC: false,
              charging: false, charged: false, emptyMinutes: 320, fullMinutes: nil))
    }

    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : Entry(date: Date(), battery: Reader.read()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        let entry = Entry(date: Date(), battery: Reader.read())
        let stale = Entry(date: entry.date.addingTimeInterval(1800), battery: nil, stale: true)
        completion(Timeline(entries: [entry, stale], policy: .after(entry.date.addingTimeInterval(900))))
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
                    if family == .systemMedium, battery.minutes != nil {
                        Spacer()
                        VStack(alignment: .trailing, spacing: 1) {
                            Text(battery.duration).font(.system(size: 25, weight: .medium))
                            Text(battery.estimateLabel).font(.caption).foregroundStyle(.secondary)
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
        StaticConfiguration(kind: "WattchBattery", provider: Provider()) { entry in
            BatteryWidgetView(entry: entry)
        }
        .configurationDisplayName("Wattch")
        .description("Battery level and power source at last refresh. Open Wattch for current readings.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
