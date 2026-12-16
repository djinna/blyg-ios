import CoreLocation

/// Where the phone is now, once: a taken photo's place. Reading the updates asks for When In Use access.
nonisolated enum CurrentLocation {
    enum Failure: Error { case refused, unavailable }

    static func once() async throws -> CLLocation {
        return try await withThrowingTaskGroup(of: CLLocation.self) { group in
            group.addTask {
                // Reading the updates is what asks for access and starts the fix, so a withdrawn request stops here.
                try Task.checkCancellation()
                for try await update in CLLocationUpdate.liveUpdates() {
                    if update.authorizationDenied || update.authorizationDeniedGlobally || update.authorizationRestricted {
                        throw Failure.refused
                    }
                    if let location = update.location { return location }
                }
                throw Failure.unavailable
            }
            group.addTask {
                try await Task.sleep(for: .seconds(30))
                throw Failure.unavailable
            }
            defer { group.cancelAll() }
            guard let location = try await group.next() else { throw Failure.unavailable }
            return location
        }
    }
}
