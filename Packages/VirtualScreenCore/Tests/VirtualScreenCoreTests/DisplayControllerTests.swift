import CoreGraphics
import Foundation
import Testing
@testable import VirtualScreenCore

// Serialized because every test uses the same defaults domain.
@MainActor
@Suite(.serialized)
struct DisplayControllerTests {
    private static let defaultsSuite = "VirtualScreenCoreTests"
    private static let displayID: CGDirectDisplayID = 42
    private static let small = DisplaySelection(resolution: Resolution(width: 1920, height: 1080), hiDPI: false)

    private let backend = FakeBackend()
    private let settings: AppSettings
    private let controller: DisplayController

    init() throws {
        let defaults = try #require(UserDefaults(suiteName: Self.defaultsSuite))
        defaults.removePersistentDomain(forName: Self.defaultsSuite)
        settings = AppSettings(defaults: defaults)
        controller = DisplayController(settings: settings, backend: backend, recreateDelay: .milliseconds(1))
    }

    @Test func startsInTheSavedModeAsMainDisplay() async {
        controller.startIfEnabled()
        await waitFor(.on(Self.displayID))
        #expect(backend.current == .defaultSelection)
        #expect(backend.madeMain == [Self.displayID])
    }

    @Test func appliesASelectionMadeWhileStarting() async {
        backend.isOnline = false
        controller.startIfEnabled()
        controller.select(Self.small)
        backend.isOnline = true
        await waitFor(.on(Self.displayID))
        #expect(backend.current == Self.small)
        controller.syncWithSystem()
        #expect(settings.selection == Self.small)
    }

    @Test func becomesMainEvenWhenTheModeIsUnavailable() async {
        backend.failsToActivate = true
        controller.startIfEnabled()
        await waitFor(.on(Self.displayID))
        #expect(backend.madeMain == [Self.displayID])
    }

    @Test func keepsTheRunningModeWhenSwitchingFails() async {
        controller.startIfEnabled()
        await waitFor(.on(Self.displayID))
        backend.failsToActivate = true
        controller.select(Self.small)
        #expect(settings.selection == .defaultSelection)
    }

    @Test func recreatesTheDisplayAfterTheSystemRemovesIt() async {
        controller.startIfEnabled()
        await waitFor(.on(Self.displayID))
        backend.terminate?()
        #expect(controller.status == .starting)
        await waitFor(.on(Self.displayID))
        #expect(backend.createCount == 2)
    }

    @Test func turnsOffWhenDisabledOutsideTheAppBeforeRecreation() async {
        controller.startIfEnabled()
        await waitFor(.on(Self.displayID))
        settings.isEnabled = false
        backend.terminate?()
        await waitFor(.off)
        #expect(backend.createCount == 1)
    }

    @Test func ignoresTerminationAfterBeingTurnedOff() async {
        controller.startIfEnabled()
        await waitFor(.on(Self.displayID))
        controller.setEnabled(false)
        backend.terminate?()
        #expect(controller.status == .off)
    }

    private func waitFor(_ status: DisplayController.Status, sourceLocation: SourceLocation = #_sourceLocation) async {
        let deadline = ContinuousClock.now + .seconds(2)
        while controller.status != status, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(1))
        }
        #expect(controller.status == status, sourceLocation: sourceLocation)
    }
}

@MainActor
private final class FakeBackend: DisplayBackend {
    private final class Handle: DisplayHandle {
        let id: CGDirectDisplayID = 42
    }

    var isOnline = true
    var failsToActivate = false
    private(set) var current: DisplaySelection?
    private(set) var madeMain: [CGDirectDisplayID] = []
    private(set) var createCount = 0
    private(set) var terminate: (@MainActor () -> Void)?

    func createDisplay(plan: ModePlan, onTermination: @escaping @MainActor () -> Void) throws -> any DisplayHandle {
        createCount += 1
        terminate = onTermination
        current = DisplaySelection(resolution: plan.resolution, hiDPI: plan.hiDPI)
        return Handle()
    }

    func waitUntilOnline(_ id: CGDirectDisplayID, timeout: Duration) async -> Bool {
        while !isOnline { await Task.yield() }
        return true
    }

    func activateMode(on id: CGDirectDisplayID, plan: ModePlan) throws {
        if failsToActivate { throw DisplayConfigurationError.modeNotFound(plan) }
        current = DisplaySelection(resolution: plan.resolution, hiDPI: plan.hiDPI)
    }

    func makeMain(_ id: CGDirectDisplayID) throws {
        madeMain.append(id)
    }

    func currentSelection(of id: CGDirectDisplayID) -> DisplaySelection? {
        current
    }
}
