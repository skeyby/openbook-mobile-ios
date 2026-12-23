import CoreLocation
import Observation
import OpenBookCore

/// A separate manager per explicit request keeps cancelled callbacks out of the draft.
@MainActor @Observable
final class PostLocationRequest {
    private(set) var isPending = false
    private(set) var message: String?
    @ObservationIgnored private var manager: CLLocationManager?
    @ObservationIgnored private var delegate: LocationDelegate?
    @ObservationIgnored private var timeout: Task<Void, Never>?
    @ObservationIgnored private var completion: ((PostCoordinates) -> Void)?

    func start(onLocation: @escaping (PostCoordinates) -> Void) {
        guard manager == nil else { return }
        let manager = CLLocationManager()
        let delegate = LocationDelegate { [weak self] id, event in self?.receive(event, for: id) }
        self.manager = manager
        self.delegate = delegate
        completion = onLocation
        isPending = true
        message = nil
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
        manager.delegate = delegate
        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        } else {
            receive(.authorizationChanged, for: delegate.id)
        }
    }

    func cancel() {
        timeout?.cancel()
        timeout = nil
        manager?.delegate = nil
        manager?.stopUpdatingLocation()
        manager = nil
        delegate = nil
        completion = nil
        isPending = false
        message = nil
    }

    private func receive(_ event: LocationDelegate.Event, for id: UUID) {
        guard delegate?.id == id, let manager else { return }
        switch event {
        case .authorizationChanged: authorizationChanged(for: manager, id: id)
        case .finished(let location, let denied): finish(location: location, denied: denied)
        }
    }

    private func authorizationChanged(for manager: CLLocationManager, id: UUID) {
        switch manager.authorizationStatus {
        case .notDetermined: break
        case .authorizedAlways, .authorizedWhenInUse:
            guard timeout == nil else { return }
            manager.requestLocation()
            timeout = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(20)) } catch { return }
                self?.receive(.finished(nil, denied: false), for: id)
            }
        case .denied, .restricted:
            finish(location: nil, denied: true)
        @unknown default:
            finish(location: nil, denied: false)
        }
    }

    private func finish(location: PostCoordinates?, denied: Bool) {
        let onLocation = completion
        cancel()
        if let location {
            onLocation?(location)
        } else if denied {
            message = L10n.text("location.denied")
        } else {
            message = L10n.text("location.failed")
        }
    }
}

private final class LocationDelegate: NSObject, CLLocationManagerDelegate {
    enum Event: Sendable {
        case authorizationChanged
        case finished(PostCoordinates?, denied: Bool)
    }

    let id = UUID()
    private let receive: @MainActor @Sendable (UUID, Event) -> Void

    init(receive: @escaping @MainActor @Sendable (UUID, Event) -> Void) {
        self.receive = receive
    }

    private func send(_ event: Event) {
        Task { @MainActor [id, receive] in receive(id, event) }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        send(.authorizationChanged)
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let location = locations.last.flatMap { value -> PostCoordinates? in
            guard value.horizontalAccuracy >= 0, abs(value.timestamp.timeIntervalSinceNow) <= 120 else { return nil }
            return PostCoordinates(latitude: value.coordinate.latitude, longitude: value.coordinate.longitude)
        }
        send(.finished(location, denied: false))
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        send(.finished(nil, denied: (error as? CLError)?.code == .denied))
    }
}
