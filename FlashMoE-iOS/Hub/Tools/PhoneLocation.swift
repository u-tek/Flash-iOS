/*
 * PhoneLocation.swift — where the phone is, once, for a tool that needs it. iOS asks for
 * access the first time.
 */

import CoreLocation
import UIKit
import HubKit

@MainActor
final class PhoneLocation: NSObject, CLLocationManagerDelegate {
    private static var asking: Set<PhoneLocation> = []   // kept until they have an answer
    private static var refused: ProviderError {
        ProviderError("Location access is off. The user can turn it on in the Settings app → Flash-MoE → Location, or name a place instead.")
    }

    private let manager = CLLocationManager()
    private var waiting: CheckedContinuation<CLLocation, Error>?
    private var asked = false

    /// `metres`: how exact it has to be; rougher is quicker.
    static func here(within metres: Double) async throws -> CLLocation {
        let l = PhoneLocation()
        return try await withTaskCancellationHandler {
            try await l.find(within: metres)
        } onCancel: {
            Task { @MainActor in l.finish(.failure(CancellationError())) }
        }
    }

    private func find(within metres: Double) async throws -> CLLocation {
        try Task.checkCancellation()
        switch manager.authorizationStatus {
        case .denied, .restricted:
            throw Self.refused
        case .notDetermined where UIApplication.shared.applicationState == .background:
            throw ProviderError("The app hasn't been given the phone's location yet, and can only ask while it's open. Name a place instead.")
        default: break
        }
        if let l = manager.location, l.horizontalAccuracy >= 0, l.horizontalAccuracy <= metres, l.timestamp.timeIntervalSinceNow > -300 { return l }
        manager.desiredAccuracy = metres
        Self.asking.insert(self)
        return try await withCheckedThrowingContinuation { c in
            waiting = c
            manager.delegate = self
            if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() } else { request() }
        }
    }

    private func request() {
        guard !asked, waiting != nil else { return }
        asked = true
        manager.requestLocation()
        Task { @MainActor [weak self] in   // it gives up by itself after about 10 seconds; this is for when it doesn't
            try? await Task.sleep(for: .seconds(20))
            self?.finish(.failure(ProviderError("The phone couldn't tell where it is. Name a place instead.")))
        }
    }

    private func finish(_ r: Result<CLLocation, Error>) {
        guard let c = waiting else { return }
        waiting = nil
        manager.delegate = nil
        Self.asking.remove(self)
        c.resume(with: r)
    }

    // iOS calls these on the thread the manager was made on: the main one

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated {
            switch self.manager.authorizationStatus {
            case .notDetermined: break   // the question is still on screen
            case .denied, .restricted: finish(.failure(Self.refused))
            default: request()
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let l = locations.last else { return }
        MainActor.assumeIsolated { finish(.success(l)) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        let off = (error as? CLError)?.code == .denied
        MainActor.assumeIsolated {
            finish(.failure(off ? Self.refused : ProviderError("The phone couldn't tell where it is. Name a place instead.")))
        }
    }
}
