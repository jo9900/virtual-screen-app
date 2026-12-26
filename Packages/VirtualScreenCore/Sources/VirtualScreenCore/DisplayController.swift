import CoreGraphics
import Foundation
import OSLog

/// Owns the virtual display and keeps it in line with `AppSettings`.
@MainActor
public final class DisplayController {
    public enum Status: Equatable {
        case off
        case starting
        case on(CGDirectDisplayID)
        case failed
    }

    private static let onlineTimeout: Duration = .seconds(5)

    private let settings: AppSettings
    private let backend: any DisplayBackend
    private let recreateDelay: Duration
    private let logger = Logger(subsystem: "io.github.jo9900.VirtualScreen", category: "display")
    private var display: (any DisplayHandle)?
    // Bumped whenever the display is released, so late callbacks from an old display are ignored.
    private var generation = 0
    private var recreateTask: Task<Void, Never>?

    public private(set) var status: Status = .off {
        didSet { onChange?() }
    }

    public var onChange: (() -> Void)?

    /// Follows the actual state rather than the saved flag, which can be edited outside the app.
    public var isActive: Bool { status != .off }
    public var selection: DisplaySelection { settings.selection }

    public init(
        settings: AppSettings,
        backend: any DisplayBackend = SystemDisplayBackend(),
        recreateDelay: Duration = .seconds(3)
    ) {
        self.settings = settings
        self.backend = backend
        self.recreateDelay = recreateDelay
    }

    public func startIfEnabled() {
        if settings.isEnabled { start() }
    }

    public func setEnabled(_ enabled: Bool) {
        settings.isEnabled = enabled
        if enabled { start() } else { stop() }
    }

    public func retry() {
        start()
    }

    /// Switches the running display in place; every preset is registered, so no restart is needed.
    public func select(_ selection: DisplaySelection) {
        settings.selection = selection
        guard case .on(let id) = status else {
            onChange?()
            return
        }
        do {
            try backend.activateMode(on: id, plan: selection.plan)
        } catch {
            logger.error("Switching mode failed: \(String(describing: error), privacy: .public)")
            if let current = backend.currentSelection(of: id) { settings.selection = current }
        }
        onChange?()
    }

    /// Adopts a preset mode chosen elsewhere (e.g. System Settings) as the saved selection.
    public func syncWithSystem() {
        defer { onChange?() }
        guard case .on(let id) = status,
              let current = backend.currentSelection(of: id),
              current != settings.selection
        else { return }
        settings.selection = current
    }

    private func start() {
        release()
        let startGeneration = generation
        status = .starting

        let plan = settings.selection.plan
        let newDisplay: any DisplayHandle
        do {
            newDisplay = try backend.createDisplay(plan: plan) { [weak self] in
                self?.displayWasTerminated(generation: startGeneration)
            }
        } catch {
            logger.error("Creating the display failed: \(String(describing: error), privacy: .public)")
            status = .failed
            return
        }
        display = newDisplay

        let id = newDisplay.id
        Task {
            let online = await backend.waitUntilOnline(id, timeout: Self.onlineTimeout)
            guard startGeneration == generation else { return }
            guard online else {
                logger.error("Display \(id) did not come online")
                release()
                status = .failed
                return
            }
            configure(id)
            status = .on(id)
        }
    }

    /// If a step fails, the display still works in whatever mode or position macOS chose.
    private func configure(_ id: CGDirectDisplayID) {
        do {
            // The selection may have changed since the display was created.
            try backend.activateMode(on: id, plan: settings.selection.plan)
        } catch {
            logger.error("Setting the mode of display \(id) failed: \(String(describing: error), privacy: .public)")
        }
        do {
            try backend.makeMain(id)
        } catch {
            logger.error("Making display \(id) the main display failed: \(String(describing: error), privacy: .public)")
        }
    }

    private func stop() {
        release()
        status = .off
    }

    private func release() {
        recreateTask?.cancel()
        recreateTask = nil
        generation += 1
        display = nil
    }

    private func displayWasTerminated(generation terminatedGeneration: Int) {
        guard terminatedGeneration == generation else { return }
        logger.error("The system removed the virtual display; recreating it")
        release()
        status = .starting
        recreateTask = Task {
            try? await Task.sleep(for: recreateDelay)
            guard !Task.isCancelled else { return }
            // The saved flag can be edited outside the app while the display is gone.
            if settings.isEnabled { start() } else { stop() }
        }
    }
}
