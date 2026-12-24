import XCTest
import WidgetSandbox
import WidgetSandboxNova

/// The base of every test class here. Its class `setUp` registers Nova before the class's first test: the only way an
/// engine gets into a process.
class QuickJSTestCase: XCTestCase {
    override class func setUp() {
        super.setUp()
        registerNovaEngine()
    }
}
