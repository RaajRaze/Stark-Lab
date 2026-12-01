import Observation

/// Whether a window can currently be seen. Animations pause when it can't.
@MainActor
@Observable
final class WindowActivity {
    var isVisible = true
}
