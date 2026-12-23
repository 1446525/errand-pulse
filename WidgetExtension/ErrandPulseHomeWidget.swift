import SwiftUI
import WidgetKit

struct ErrandPulseWidgetEntry: TimelineEntry {
    let date: Date
}

struct ErrandPulseTimelineProvider: TimelineProvider {
    func placeholder(in context: Context) -> ErrandPulseWidgetEntry {
        ErrandPulseWidgetEntry(date: .now)
    }

    func getSnapshot(in context: Context, completion: @escaping (ErrandPulseWidgetEntry) -> Void) {
        completion(ErrandPulseWidgetEntry(date: .now))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ErrandPulseWidgetEntry>) -> Void) {
        let timeline = Timeline(entries: [ErrandPulseWidgetEntry(date: .now)], policy: .never)
        completion(timeline)
    }
}

struct ErrandPulseWidgetEntryView: View {
    let entry: ErrandPulseWidgetEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .font(.title2.weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)
            Spacer(minLength: 0)
            Text("Errand Pulse")
                .font(.headline)
                .foregroundStyle(.primary)
            Text("Your shared errand board will appear here.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(3)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .containerBackground(for: .widget) {
            Color(.secondarySystemGroupedBackground)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Errand Pulse. Your shared errand board will appear here.")
    }
}

struct ErrandPulseHomeWidget: Widget {
    private let kind = "ErrandPulseHomeWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: ErrandPulseTimelineProvider()) { entry in
            ErrandPulseWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("Errand Pulse")
        .description("Keep the household errand board close at hand.")
        .supportedFamilies([.systemSmall])
    }
}

#Preview(as: .systemSmall) {
    ErrandPulseHomeWidget()
} timeline: {
    ErrandPulseWidgetEntry(date: .now)
}
