import CoreLocation

/// Одноразовое определение места — для отметки «Пришёл» по геолокации офиса.
final class Geo: NSObject, CLLocationManagerDelegate {
    static let shared = Geo()
    private let m = CLLocationManager()
    private var cont: CheckedContinuation<CLLocation?, Never>?

    override init() {
        super.init()
        m.delegate = self
        m.desiredAccuracy = kCLLocationAccuracyBest
    }

    @MainActor
    func current() async -> CLLocation? {
        if cont != nil { return nil }
        return await withCheckedContinuation { c in
            cont = c
            switch m.authorizationStatus {
            case .notDetermined: m.requestWhenInUseAuthorization()
            case .denied, .restricted: finish(nil)
            default: m.requestLocation()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 14) { [weak self] in self?.finish(nil) }
        }
    }
    private func finish(_ l: CLLocation?) {
        guard let c = cont else { return }
        cont = nil
        c.resume(returning: l)
    }
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard cont != nil else { return }
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways: manager.requestLocation()
        case .denied, .restricted: finish(nil)
        default: break
        }
    }
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) { finish(locations.last) }
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) { finish(nil) }
}
