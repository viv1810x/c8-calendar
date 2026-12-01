import SwiftUI
import CoreLocation

/// Settings → Special Calendars: optional moon, sky and photography events. Everything starts off.
struct SpecialCalendarsView: View {
    @EnvironmentObject var settings: AppSettings
    @StateObject private var locator = LocationFetcher()
    @State private var latText = ""
    @State private var lonText = ""

    private var allOn: Bool { settings.specialCalendars.count == SpecialKind.allCases.count }
    private var needsLocation: Bool { settings.specialKinds.contains { $0.needsLocation } }

    var body: some View {
        Form {
            Section {
                Button(allOn ? "Deselect All" : "Select All") {
                    settings.specialCalendars = allOn ? [] : Set(SpecialKind.allCases.map(\.rawValue))
                }
                .bold()
                Text(settings.specialCalendars.isEmpty ? "All off." : "\(settings.specialCalendars.count) of \(SpecialKind.allCases.count) on.")
                    .font(.footnote).foregroundStyle(.secondary)
            } footer: {
                Text("Calculated on this device for any year, no internet needed. These events are read-only and are never uploaded to your server.")
            }

            ForEach(SpecialKind.Group.allCases, id: \.self) { group in
                Section {
                    ForEach(SpecialKind.allCases.filter { $0.group == group }) { kind in
                        Toggle(isOn: binding(kind)) {
                            Label {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(kind.title)
                                    Text(kind.detail).font(.caption).foregroundStyle(.secondary)
                                }
                            } icon: { Image(systemName: kind.symbol).foregroundStyle(Color(hex: group.colorHex)) }
                        }
                    }
                } header: {
                    HStack {
                        Circle().fill(Color(hex: group.colorHex)).frame(width: 8, height: 8)
                        Text(group.rawValue)
                    }
                } footer: {
                    if group == .photography { Text("Sun times need a location (below).") }
                }
            }

            Section {
                if let la = settings.specialLatitude, let lo = settings.specialLongitude {
                    LabeledContent("Location", value: settings.specialPlace.isEmpty ? String(format: "%.3f, %.3f", la, lo) : settings.specialPlace)
                } else {
                    Text(needsLocation ? "Set a location to see sunrise, golden hour and the other sun times." : "Only needed for the Photography calendars.")
                        .font(.footnote).foregroundStyle(needsLocation ? .orange : .secondary)
                }
                Button {
                    locator.request { loc, place in
                        settings.specialLatitude = loc.coordinate.latitude
                        settings.specialLongitude = loc.coordinate.longitude
                        settings.specialPlace = place ?? ""
                        latText = String(format: "%.4f", loc.coordinate.latitude)
                        lonText = String(format: "%.4f", loc.coordinate.longitude)
                    }
                } label: { Label(locator.busy ? "Finding you…" : "Use Current Location", systemImage: "location") }
                .disabled(locator.busy)
                if let e = locator.error { Text(e).font(.footnote).foregroundStyle(.orange) }
                HStack {
                    TextField("Latitude", text: $latText).keyboardType(.numbersAndPunctuation)
                    TextField("Longitude", text: $lonText).keyboardType(.numbersAndPunctuation)
                    Button("Set") {
                        if let la = Double(latText.replacingOccurrences(of: ",", with: ".")), let lo = Double(lonText.replacingOccurrences(of: ",", with: ".")),
                           abs(la) <= 90, abs(lo) <= 180 {
                            settings.specialLatitude = la; settings.specialLongitude = lo; settings.specialPlace = ""
                        }
                    }
                }
                if settings.specialLatitude != nil {
                    Button("Clear Location", role: .destructive) {
                        settings.specialLatitude = nil; settings.specialLongitude = nil; settings.specialPlace = ""
                        latText = ""; lonText = ""
                    }
                }
            } header: { Text("Location for sun times") } footer: {
                Text("Kept on this device only. Example: 40.7128, -74.0060 for New York.")
            }
        }
        .navigationTitle("Special Calendars")
        .onAppear {
            if let la = settings.specialLatitude { latText = String(format: "%.4f", la) }
            if let lo = settings.specialLongitude { lonText = String(format: "%.4f", lo) }
        }
    }

    private func binding(_ kind: SpecialKind) -> Binding<Bool> {
        Binding(get: { settings.specialCalendars.contains(kind.rawValue) },
                set: { on in if on { settings.specialCalendars.insert(kind.rawValue) } else { settings.specialCalendars.remove(kind.rawValue) } })
    }
}

/// One-shot "where am I" for the sun-time calendars.
@MainActor
final class LocationFetcher: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var busy = false
    @Published var error: String?
    private let manager = CLLocationManager()
    private var done: ((CLLocation, String?) -> Void)?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    func request(_ completion: @escaping (CLLocation, String?) -> Void) {
        done = completion
        error = nil
        busy = true
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .denied, .restricted: busy = false; error = "Location access is off. Allow it in Settings, or type the coordinates."
        default: manager.requestLocation()
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        Task { @MainActor in
            guard self.busy else { return }
            switch m.authorizationStatus {
            case .authorizedAlways, .authorizedWhenInUse: m.requestLocation()
            case .denied, .restricted: self.busy = false; self.error = "Location access is off. Allow it in Settings, or type the coordinates."
            default: break
            }
        }
    }
    nonisolated func locationManager(_ m: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last else { return }
        Task { @MainActor in
            let place = try? await CLGeocoder().reverseGeocodeLocation(loc).first
            let name = [place?.locality, place?.administrativeArea].compactMap { $0 }.joined(separator: ", ")
            self.busy = false
            self.done?(loc, name.isEmpty ? nil : name)
        }
    }
    nonisolated func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.busy = false; self.error = "Couldn't find your location. Type the coordinates instead." }
    }
}
