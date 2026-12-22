import MusicKit
import Observation

/// Whether the Apple Music account can take the songs Crossplay adds: a subscription that plays catalog
/// songs, with Sync Library on. Unknown until Apple Music access is granted.
@MainActor @Observable
final class LibrarySyncStatus {
    enum Problem: Equatable {
        case noSubscription
        case syncLibraryOff
    }

    private(set) var problem: Problem?
    @ObservationIgnored private var hasReading = false
    @ObservationIgnored private var updates: Task<Void, Never>?

    /// Reads the subscription now and follows its changes. Safe to call again, for example after access
    /// is granted; a call before access is granted does nothing.
    func start() {
        guard updates == nil, MusicAuthorization.currentStatus == .authorized else { return }
        updates = Task { [weak self] in
            for await subscription in MusicSubscription.subscriptionUpdates {
                self?.apply(subscription)
            }
        }
    }

    private func apply(_ subscription: MusicSubscription) {
        let problem: Problem? =
            if !subscription.canPlayCatalogContent { .noSubscription }
            else if !subscription.hasCloudLibraryEnabled { .syncLibraryOff }
            else { nil }
        guard !hasReading || problem != self.problem else { return }
        hasReading = true
        self.problem = problem
        DiagnosticsLog.log("library sync: catalog=\(subscription.canPlayCatalogContent) syncLibrary=\(subscription.hasCloudLibraryEnabled)")
    }
}
