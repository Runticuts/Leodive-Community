import Foundation
import Security
import XCTest

final class PlanTests: XCTestCase {
  func testPermissionAndCallback() throws {
    let a = Attempt(port: 6500, hostID: "urn:uuid:" + UUID().uuidString, previous: "client")
    let bad = [
      "state=wrong&client_id=client&code=x", "state=" + a.state + "&code=x&code=y",
      "state=" + a.state + "&code=x&client_id=wrong", "state=" + a.state + "&error=access_denied",
    ]
    for query in bad {
      if case .success = a.parse(
        "GET /auth/callback?" + query + " HTTP/1.1\r\nHost: " + a.authority)
      {
        XCTFail()
      }
    }
    XCTAssertNil(
      a.parse("GET /auth/callback?state=" + a.state + "&code=x HTTP/1.1\r\nHost: localhost:6500"))
    let reg = Registration(client: "test", subject: "one")
    for scopes in [
      "openid", "resource.invoke", "chatgpt.tokens.use.direct",
      "resource.invoke chatgpt.tokens.use.direct.other", Attempt.scopes,
    ] {
      let s = Session(
        registration: reg, access: "fixture", refresh: "fixture", identity: "fixture",
        scopes: scopes, expires: Date())
      XCTAssertEqual(s.allowed, scopes == Attempt.scopes)
    }
  }
  func testStream() throws {
    XCTAssertNil(
      try PlanAPI.completed(
        Data(#"{"type":"response.output_text.delta","delta":"Open Clock"}"#.utf8)))
    let sample =
      #"{"type":"response.completed","response":{"status":"completed","output":[{"type":"message","role":"assistant","content":[{"type":"output_text","text":"World Clock"}]}]}}"#
    XCTAssertEqual(try PlanAPI.completed(Data(sample.utf8)), "World Clock")
    for bad in ["incomplete", "refusal", "tool_call", "user"] {
      let original = [
        "incomplete": "completed", "refusal": "output_text", "tool_call": "message",
        "user": "assistant",
      ][bad]!
      XCTAssertThrowsError(
        try PlanAPI.completed(Data(sample.replacingOccurrences(of: original, with: bad).utf8)))
    }
  }
  func testKeychainRoundTrip() throws {
    let key = "fixture-" + UUID().uuidString
    defer { try? Vault.clear(key) }
    try Vault.save("first", as: key)
    try Vault.save("rotated", as: key)
    let value: String? = try Vault.read(key)
    XCTAssertEqual(value, "rotated")
    try Vault.clear(key)
    let empty: String? = try Vault.read(key)
    XCTAssertNil(empty)
  }
  func testVerifiedIdentity() throws {
    let attrs: [String: Any] = [
      kSecAttrKeyType as String: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits as String: 2048,
    ]
    let signing = try XCTUnwrap(SecKeyCreateRandomKey(attrs as CFDictionary, nil))
    let publicKey = try XCTUnwrap(SecKeyCopyPublicKey(signing))
    let der = try XCTUnwrap(SecKeyCopyExternalRepresentation(publicKey, nil)) as Data
    // Apple-generated 2048-bit PKCS#1 fixture with the standard public exponent.
    XCTAssertEqual(der.count, 270)
    let key = SigningKeys.JWK(
      kid: "fixture", kty: "RSA", n: Data(der[9..<265]).url64, e: "AQAB", alg: "RS256", use: "sig")
    let set = SigningKeys(keys: [key])
    let head = Data(#"{"alg":"RS256","kid":"fixture"}"#.utf8).url64
    let body = Data(
      #"{"iss":"https://auth.openai.com","sub":"abc","aud":"client","exp":2000,"iat":1000,"nonce":"test"}"#
        .utf8
    ).url64
    let data = Data((head + "." + body).utf8)
    let sig =
      try XCTUnwrap(
        SecKeyCreateSignature(signing, .rsaSignatureMessagePKCS1v15SHA256, data as CFData, nil))
      as Data
    let token = head + "." + body + "." + sig.url64
    let now = Date(timeIntervalSince1970: 1100)
    XCTAssertEqual(try set.verify(token, client: "client", nonce: "test", now: now).subject, "abc")
    XCTAssertThrowsError(try set.verify(token, client: "other", nonce: "test", now: now))
    XCTAssertThrowsError(try set.verify(token, client: "client", nonce: "wrong", now: now))
    XCTAssertThrowsError(
      try set.verify(token, client: "client", nonce: "test", now: Date(timeIntervalSince1970: 2000))
    )
    XCTAssertThrowsError(try set.verify(token + "A", client: "client", nonce: "test", now: now))
  }
}
