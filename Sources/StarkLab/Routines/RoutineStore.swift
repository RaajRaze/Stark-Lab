import Foundation
import Observation
import StarkLabCore

/// Keeps the user's routines in the app's saved settings.
@MainActor
@Observable
final class RoutineStore {
    private static let key = "routines"
    private static let unreadableKey = "routines.unreadable"

    private(set) var routines: [Routine]
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        guard let data = defaults.data(forKey: Self.key) else {
            routines = Routine.starters  // First time.
            return
        }
        if let saved = try? JSONDecoder().decode([Routine].self, from: data) {
            routines = saved
        } else {
            // Set it aside, so saving doesn't destroy it.
            defaults.set(data, forKey: Self.unreadableKey)
            routines = []
        }
    }

    /// Adds or replaces a routine. Returns what's wrong; nothing is saved unless
    /// the list is empty.
    func save(_ routine: Routine) -> [String] {
        var tidied = routine
        tidied.name = routine.name.trimmingCharacters(in: .whitespaces)
        var problems = RoutineRules.problems(
            in: tidied, others: routines,
            catalog: ApplicationCatalog(applications: ApplicationScanner.standard.scan()))
        let existing = routines.firstIndex { $0.id == tidied.id }
        if existing == nil && routines.count >= RoutineRules.maximumRoutines {
            problems.append("You can have up to \(RoutineRules.maximumRoutines) routines.")
        }
        guard problems.isEmpty else { return problems }

        if let existing {
            routines[existing] = tidied
        } else {
            routines.append(tidied)
        }
        persist()
        return []
    }

    func delete(_ id: Routine.ID) {
        routines.removeAll { $0.id == id }
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(routines) {
            defaults.set(data, forKey: Self.key)
        }
    }
}
