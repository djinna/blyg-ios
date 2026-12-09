import SwiftUI
import WidgetKit

/// A watch-face complication and Smart Stack card. Each opens Blyglet, whose first screen is New post.
struct NewPostEntry: TimelineEntry { let date: Date }

struct NewPostProvider: TimelineProvider {
    func placeholder(in context: Context) -> NewPostEntry { NewPostEntry(date: .now) }
    func getSnapshot(in context: Context, completion: @escaping (NewPostEntry) -> Void) { completion(NewPostEntry(date: .now)) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<NewPostEntry>) -> Void) {
        completion(Timeline(entries: [NewPostEntry(date: .now)], policy: .never))
    }
}

struct NewPostView: View {
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            switch family {
            case .accessoryRectangular:
                VStack(alignment: .leading) {
                    Label("Blyglet", systemImage: "square.and.pencil").font(.headline)
                    Text("New post")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            case .accessoryCorner:
                Image(systemName: "square.and.pencil").widgetLabel("New post")
            default:
                Image(systemName: "square.and.pencil").font(.title3)
            }
        }
        .containerBackground(.fill.tertiary, for: .widget)
    }
}

struct NewPostWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "net.jdbb.blyg.watchkitapp.widget.newpost", provider: NewPostProvider()) { _ in
            NewPostView()
        }
        .configurationDisplayName("New post")
        .description("Start a post to your blyg.")
        .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryRectangular])
    }
}

@main
struct BlygWatchWidgets: WidgetBundle {
    var body: some Widget { NewPostWidget() }
}
