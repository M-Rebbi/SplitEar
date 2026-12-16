import Foundation

// Minimal test harness: each test file exposes an array of (name, function),
// collected in `allTests`. Run with Tests/run.sh.

nonisolated(unsafe) var currentFailures: [String] = []

func check(_ condition: Bool, _ message: String,
           file: StaticString = #file, line: UInt = #line) {
    if !condition {
        let name = ("\(file)" as NSString).lastPathComponent
        currentFailures.append("\(name):\(line): \(message)")
    }
}

/// Settings kept in memory. A real suite would leave a file in ~/Library/Preferences
/// for every test. Overrides only the methods `RouteStore` uses.
final class MemoryDefaults: UserDefaults {
    private var values: [String: Any] = [:]
    override func data(forKey key: String) -> Data? { values[key] as? Data }
    override func bool(forKey key: String) -> Bool { values[key] as? Bool ?? false }
    override func set(_ value: Any?, forKey key: String) { values[key] = value }
    override func set(_ value: Bool, forKey key: String) { values[key] = value }
}

func freshDefaults() -> UserDefaults { MemoryDefaults(suiteName: nil)! }

let allTests: [(String, () -> Void)] = appRouteTests + appOwnerTests + routePlannerTests + pickerModelTests + routerTests + headsetWarningTests

@main
struct TestRunner {
    static func main() {
        var failed = 0
        for (name, test) in allTests {
            currentFailures = []
            test()
            if currentFailures.isEmpty {
                print("PASS \(name)")
            } else {
                failed += 1
                for f in currentFailures { print("FAIL \(name): \(f)") }
            }
        }
        print("\(allTests.count - failed)/\(allTests.count) passed")
        exit(failed == 0 ? 0 : 1)
    }
}
