import XCTest
@testable import AppCoreShared

/// Pins the measured session XMP auto-sync policy: one tri-state integer
/// ("MetadataSyncing" - off / load / load & sync) read through the
/// NSUserDefaults(Image) category (autoload > 0, autosync > 1), with the
/// ignore window forcing both getters off.
final class MetadataSyncPolicyTests: XCTestCase {
    private let key = XMPManager.metadataSyncingDefaultsKey
    private var previous: Any?

    override func setUpWithError() throws {
        previous = UserDefaults.standard.object(forKey: key)
    }

    override func tearDownWithError() throws {
        if let previous {
            UserDefaults.standard.set(previous, forKey: key)
        } else {
            UserDefaults.standard.removeObject(forKey: key)
        }
        XMPManager.shared.acknowledgeAutoSync()
    }

    func testTriStatePolicyGatesAutoloadAndAutosync() {
        XMPManager.shared.policyValue = 0
        XCTAssertFalse(XMPManager.shared.autoloadEnabled)
        XCTAssertFalse(XMPManager.shared.autosyncEnabled)

        XMPManager.shared.policyValue = 1
        XCTAssertTrue(XMPManager.shared.autoloadEnabled)
        XCTAssertFalse(XMPManager.shared.autosyncEnabled)

        XMPManager.shared.policyValue = 2
        XCTAssertTrue(XMPManager.shared.autoloadEnabled)
        XCTAssertTrue(XMPManager.shared.autosyncEnabled)
    }

    func testIgnoreWindowForcesBothGettersOff() {
        XMPManager.shared.policyValue = 2
        XCTAssertTrue(XMPManager.shared.autosyncEnabled)

        XMPManager.shared.ignoreAutoSync()
        XCTAssertFalse(XMPManager.shared.autoloadEnabled)
        XCTAssertFalse(XMPManager.shared.autosyncEnabled)

        XMPManager.shared.acknowledgeAutoSync()
        XCTAssertTrue(XMPManager.shared.autoloadEnabled)
        XCTAssertTrue(XMPManager.shared.autosyncEnabled)
    }

    func testUnsetKeyMeansOff() {
        UserDefaults.standard.removeObject(forKey: key)
        XCTAssertFalse(XMPManager.shared.autoloadEnabled)
        XCTAssertFalse(XMPManager.shared.autosyncEnabled)
    }
}
