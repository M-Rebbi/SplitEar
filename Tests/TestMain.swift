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
