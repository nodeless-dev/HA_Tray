import CoreLocation
import CoreWLAN
import Foundation

/// Reads the current SSID only after macOS has granted Location access.
/// This is intentionally used as an additional gate before sending a bearer
/// token over local HTTP; HTTPS local endpoints do not need it.
@MainActor
final class WiFiTrustReader: NSObject, @preconcurrency CLLocationManagerDelegate {
    private lazy var locationManager: CLLocationManager = {
        let manager = CLLocationManager()
        manager.delegate = self
        return manager
    }()

    private var authorizationContinuation: CheckedContinuation<Void, Never>?

    func currentSSID(requestPermission: Bool) async -> String? {
        if locationManager.authorizationStatus == .notDetermined, requestPermission {
            await requestLocationAuthorization()
        }

        guard locationManager.authorizationStatus == .authorized else {
            return nil
        }
        return CWWiFiClient.shared().interface()?.ssid()
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard manager.authorizationStatus != .notDetermined else { return }
        finishAuthorizationRequest()
    }

    private func requestLocationAuthorization() async {
        guard authorizationContinuation == nil else { return }
        await withCheckedContinuation { continuation in
            authorizationContinuation = continuation
            locationManager.requestWhenInUseAuthorization()
            if locationManager.authorizationStatus != .notDetermined {
                finishAuthorizationRequest()
            }
        }
    }

    private func finishAuthorizationRequest() {
        let continuation = authorizationContinuation
        authorizationContinuation = nil
        continuation?.resume()
    }
}
