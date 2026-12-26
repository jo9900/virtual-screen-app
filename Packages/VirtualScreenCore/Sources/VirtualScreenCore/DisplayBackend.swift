import CoreGraphics

/// A virtual display that exists for as long as this object is retained.
public protocol DisplayHandle: AnyObject {
    var id: CGDirectDisplayID { get }
}

extension VirtualDisplay: DisplayHandle {}

/// The system display operations `DisplayController` needs, so its state handling can be tested
/// without changing real displays.
@MainActor
public protocol DisplayBackend {
    func createDisplay(plan: ModePlan, onTermination: @escaping @MainActor () -> Void) throws -> any DisplayHandle
    func waitUntilOnline(_ id: CGDirectDisplayID, timeout: Duration) async -> Bool
    func activateMode(on id: CGDirectDisplayID, plan: ModePlan) throws
    func makeMain(_ id: CGDirectDisplayID) throws
    func currentSelection(of id: CGDirectDisplayID) -> DisplaySelection?
}

public struct SystemDisplayBackend: DisplayBackend {
    public init() {}

    public func createDisplay(
        plan: ModePlan,
        onTermination: @escaping @MainActor () -> Void
    ) throws -> any DisplayHandle {
        try VirtualDisplay(plan: plan) { MainActor.assumeIsolated { onTermination() } }
    }

    public func waitUntilOnline(_ id: CGDirectDisplayID, timeout: Duration) async -> Bool {
        await DisplayConfigurator.waitUntilOnline(id, timeout: timeout)
    }

    public func activateMode(on id: CGDirectDisplayID, plan: ModePlan) throws {
        try DisplayConfigurator.activateMode(on: id, plan: plan)
    }

    public func makeMain(_ id: CGDirectDisplayID) throws {
        try DisplayConfigurator.makeMain(id)
    }

    public func currentSelection(of id: CGDirectDisplayID) -> DisplaySelection? {
        guard let mode = DisplayConfigurator.currentMode(of: id) else { return nil }
        return DisplaySelection(points: mode.points, pixels: mode.pixels)
    }
}
