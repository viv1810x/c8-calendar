import SwiftUI

struct EventDetailView: View {
    @EnvironmentObject var store: CalendarStore
    @EnvironmentObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    let occurrence: Occurrence
    var onEdit: () -> Void
    @State private var confirmDelete = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(alignment: .top, spacing: 12) {
                        RoundedRectangle(cornerRadius: 3).fill(occurrence.color).frame(width: 6)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(occurrence.displayTitle).font(settings.font(22, .bold))
                            Text(whenText).font(settings.font(15)).foregroundStyle(.secondary)
                            if occurrence.isRecurring { Label("Repeats", systemImage: "repeat").font(.footnote).foregroundStyle(.secondary) }
                        }
                    }
                    .padding(.vertical, 4)
                }
                if !occurrence.location.isEmpty {
                    Section {
                        Label(occurrence.location, systemImage: "mappin.and.ellipse")
                        if let url = URL(string: "maps://?q=\(occurrence.location.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")") {
                            Link(destination: url) { Label("Open in Maps", systemImage: "map") }
                        }
                    }
                }
                if !occurrence.notes.isEmpty {
                    Section("Notes") { Text(occurrence.notes).textSelection(.enabled) }
                }
                Section {
                    LabeledContent("Calendar") {
                        HStack { Circle().fill(occurrence.color).frame(width: 10, height: 10); Text(occurrence.calendarName) }
                    }
                    if let source = sourceName { LabeledContent("Stored", value: source) }
                }
                if canEdit {
                    Section {
                        Button(role: .destructive) { confirmDelete = true } label: { Label("Delete Event", systemImage: "trash") }
                    }
                }
            }
            .navigationTitle("Event").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                if canEdit { ToolbarItem(placement: .primaryAction) { Button("Edit", action: onEdit) } }
            }
            .confirmationDialog("Delete this event?", isPresented: $confirmDelete, titleVisibility: .visible) {
                if occurrence.isRecurring {
                    Button("Delete This Event Only", role: .destructive) { store.delete(occurrence, wholeSeries: false); dismiss() }
                    Button("Delete All Future Events", role: .destructive) { store.delete(occurrence, wholeSeries: true); dismiss() }
                } else {
                    Button("Delete Event", role: .destructive) { store.delete(occurrence, wholeSeries: true); dismiss() }
                }
            }
        }
    }

    private var canEdit: Bool {
        switch occurrence.ref {
        case .stored(let id): return store.resource(id)?.calendar?.isReadOnly == false
        case .device(let id): return store.device.event(id)?.calendar.allowsContentModifications ?? false
        case .special: return false
        }
    }

    private var sourceName: String? {
        switch occurrence.ref {
        case .stored(let id):
            guard let acc = store.resource(id)?.calendar?.account else { return nil }
            return acc.kind == .local ? "On this device" : "\(acc.name) (server)"
        case .device(let id): return store.device.event(id)?.calendar.source.title
        case .special: return "Special calendar (calculated on this device)"
        }
    }

    private var whenText: String {
        let o = occurrence
        let day = Date.FormatStyle().weekday(.wide).month(.wide).day().year()
        if o.allDay {
            let last = Calendar.current.date(byAdding: .day, value: -1, to: o.end) ?? o.end
            return Calendar.current.isDate(o.start, inSameDayAs: last) ? "\(o.start.formatted(day)) · All day"
                : "\(o.start.formatted(day)) – \(last.formatted(day))"
        }
        if o.end == o.start { return "\(o.start.formatted(day))\n\(settings.time(o.start))" }
        if Calendar.current.isDate(o.start, inSameDayAs: o.end) {
            return "\(o.start.formatted(day))\n\(settings.time(o.start)) – \(settings.time(o.end))"
        }
        return "\(o.start.formatted(day)) \(settings.time(o.start)) –\n\(o.end.formatted(day)) \(settings.time(o.end))"
    }
}
