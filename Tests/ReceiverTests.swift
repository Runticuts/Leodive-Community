import Foundation
import XCTest

final class ReceiverTests: XCTestCase {
  @MainActor func testLocalBrowserReturn() async throws {
    let receiver = LoginReceiver()
    let result = expectation(description: "local callback")
    let grantReady = expectation(description: "valid grant")
    let host = "urn:uuid:" + UUID().uuidString.lowercased()
    try receiver.start(host: host, previous: nil) { pending in
      Task {
        do {
          for (state, status) in [("incorrect", 400), (pending.state, 200)] {
            let endpoint = URL(
              string: pending.redirect + "?code=fake&client_id=fixture&state=" + state)!
            let (_, response) = try await URLSession.shared.data(from: endpoint)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, status)
          }
        } catch { XCTFail("Browser return failed") }
        result.fulfill()
      }
    } finish: { answer in
      guard case .success(let grant) = answer else {
        XCTFail("No grant")
        return
      }
      XCTAssertEqual(grant.client, "fixture")
      XCTAssertEqual(grant.code, "fake")
      grantReady.fulfill()
    }
    await fulfillment(of: [result, grantReady], timeout: 10)
    receiver.stop()
  }
}
