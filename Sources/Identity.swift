import Foundation
import Security

struct Registration: Codable {
  let client, subject: String
}
struct Session: Codable {
  let registration: Registration
  let access, refresh, identity, scopes: String
  let expires: Date
  var allowed: Bool {
    let permissions = Set(scopes.split(separator: " "))
    return permissions.contains("chatgpt.tokens.use.direct")
      && permissions.contains("resource.invoke")
  }
}

enum Vault {
  private static func query(_ key: String) -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrAccount as String: key, kSecAttrService as String: "Leodive Community OAuth",
    ]
  }

  static func read<T: Decodable>(_ name: String) throws -> T? {
    var q = query(name)
    q[kSecReturnData as String] = true
    var item: CFTypeRef?
    let status = SecItemCopyMatching(q as CFDictionary, &item)
    if status == errSecItemNotFound { return nil }
    guard status == errSecSuccess, let data = item as? Data else { throw PlanError.storage }
    return try JSONDecoder().decode(T.self, from: data)
  }

  static func save<T: Encodable>(_ value: T, as name: String) throws {
    let q = query(name)
    let attrs: [String: Any] = [
      kSecValueData as String: try JSONEncoder().encode(value),
      kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
    ]
    var status = SecItemUpdate(q as CFDictionary, attrs as CFDictionary)
    if status == errSecItemNotFound {
      status = SecItemAdd(q.merging(attrs) { _, new in new } as CFDictionary, nil)
    }
    guard status == errSecSuccess else { throw PlanError.storage }
  }

  static func clear(_ name: String) throws {
    let status = SecItemDelete(query(name) as CFDictionary)
    guard status == errSecSuccess || status == errSecItemNotFound else { throw PlanError.storage }
  }

  static func hostID() throws -> String {
    if let host: String = try read("installation") { return host }
    let host = "urn:uuid:" + UUID().uuidString.lowercased()
    try save(host, as: "installation")
    return host
  }
}

struct SigningKeys: Decodable {
  struct JWK: Decodable {
    let kid, kty, n, e: String
    let alg, use: String?

    // Import the public RSA components using Security's PKCS#1 format.
    func importKey() throws -> SecKey {
      guard let modulus = Data(url64: n), let exponent = Data(url64: e),
        (256...1024).contains(modulus.count), (1...8).contains(exponent.count)
      else { throw PlanError.account }
      func der(_ tag: UInt8, _ content: Data) -> Data {
        let size = content.count
        let length: [UInt8] =
          size < 128
          ? [UInt8(size)]
          : size < 256 ? [129, UInt8(size)] : [130, UInt8(size / 256), UInt8(size % 256)]
        return Data([tag] + length) + content
      }
      func integer(_ value: Data) -> Data {
        der(2, (value.first! >= 128 ? Data([0]) : Data()) + value)
      }
      let bytes = der(48, integer(modulus) + integer(exponent))
      let attrs =
        [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic]
        as CFDictionary
      guard let key = SecKeyCreateWithData(bytes as CFData, attrs, nil) else {
        throw PlanError.account
      }
      return key
    }
  }
  let keys: [JWK]

  func verify(_ jwt: String, client: String, nonce: String?, now: Date = Date()) throws
    -> Registration
  {
    struct Header: Decodable {
      let alg, kid: String
      let crit: [String]?
    }
    struct Claims: Decodable {
      let iss, sub: String
      let aud: Audience
      let azp, nonce: String?
      let exp, iat: Double
      let nbf: Double?
    }
    let parts = jwt.components(separatedBy: ".")
    guard parts.count == 3, let h = Data(url64: parts[0]), let payload = Data(url64: parts[1]),
      let signature = Data(url64: parts[2]),
      let header = try? JSONDecoder().decode(Header.self, from: h),
      header.alg == "RS256", header.crit == nil,
      let jwk = keys.first(where: {
        $0.kid == header.kid && $0.kty == "RSA" && ($0.alg == nil || $0.alg == "RS256")
          && ($0.use == nil || $0.use == "sig")
      }),
      SecKeyVerifySignature(
        try jwk.importKey(), .rsaSignatureMessagePKCS1v15SHA256,
        Data((parts[0] + "." + parts[1]).utf8) as CFData, signature as CFData, nil),
      let claims = try? JSONDecoder().decode(Claims.self, from: payload),
      claims.iss == "https://auth.openai.com", !claims.sub.isEmpty,
      claims.aud.values.contains(client),
      claims.azp == client || (claims.azp == nil && claims.aud.values.count == 1),
      claims.exp > now.timeIntervalSince1970, claims.iat <= now.timeIntervalSince1970 + 60,
      (claims.nbf ?? 0) <= now.timeIntervalSince1970,
      nonce == nil || claims.nonce == nonce
    else { throw PlanError.account }
    return Registration(client: client, subject: claims.sub)
  }
  private struct Audience: Decodable {
    let values: [String]
    init(from decoder: Decoder) throws {
      let container = try decoder.singleValueContainer()
      if let item = try? container.decode(String.self) {
        values = [item]
      } else {
        values = try container.decode([String].self)
      }
    }
  }
}
