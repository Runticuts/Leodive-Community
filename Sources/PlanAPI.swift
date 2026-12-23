import Foundation

struct Model: Decodable, Identifiable {
  let slug, display_name, visibility: String
  var id: String { slug }
}
struct Catalog: Decodable { let models: [Model] }
struct Tokens: Decodable {
  let access_token: String
  let refresh_token, id_token, scope: String?
  let expires_in: Double
}

final class NoRedirect: NSObject, URLSessionTaskDelegate {
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
  ) {
    completionHandler(nil)
  }
}

enum PlanAPI {
  static let http: URLSession = {
    let c = URLSessionConfiguration.ephemeral
    c.httpCookieStorage = nil
    c.urlCache = nil
    c.urlCredentialStorage = nil
    c.timeoutIntervalForRequest = 30
    c.timeoutIntervalForResource = 45
    return URLSession(configuration: c, delegate: NoRedirect(), delegateQueue: nil)
  }()
  static let tokenEndpoint = "https://auth.openai.com/api/accounts/oauth/token"

  static func form(_ url: String, _ fields: [String: String]) -> URLRequest {
    var req = URLRequest(url: URL(string: url)!)
    req.httpMethod = "POST"
    req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
    let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
    req.httpBody = Data(
      fields.map { $0.key + "=" + $0.value.addingPercentEncoding(withAllowedCharacters: allowed)! }
        .joined(separator: "&").utf8)
    return req
  }

  static func check(_ response: URLResponse) throws {
    switch (response as? HTTPURLResponse)?.statusCode {
    case 200: return
    case 401, 400: throw PlanError.account
    case 403: throw PlanError.access
    case 429: throw PlanError.limit
    default: throw PlanError.network
    }
  }

  static func get<T: Decodable>(_ request: URLRequest) async throws -> T {
    let (data, response) = try await http.data(for: request)
    try check(response)
    guard data.count < 4_000_000 else { throw PlanError.network }
    return try JSONDecoder().decode(T.self, from: data)
  }

  static func tokens(
    _ fields: [String: String], client: String, nonce: String?, known: Registration?,
    old: Session? = nil
  ) async throws -> Session {
    var params = fields
    params["resource"] = Attempt.resource
    params["client_id"] = client
    let t: Tokens = try await get(form(tokenEndpoint, params))
    guard !t.access_token.isEmpty, t.expires_in > 0,
      let refresh = t.refresh_token ?? old?.refresh, !refresh.isEmpty,
      let identity = t.id_token ?? old?.identity
    else { throw PlanError.account }
    let account: Registration
    if old != nil, t.id_token == nil, let known {
      account = known
    } else {
      let keys: SigningKeys = try await get(
        URLRequest(url: URL(string: "https://auth.openai.com/.well-known/jwks.json")!))
      account = try keys.verify(identity, client: client, nonce: nonce)
    }
    guard known == nil || (account.subject == known?.subject && account.client == known?.client)
    else { throw PlanError.account }
    return Session(
      registration: account, access: t.access_token, refresh: refresh, identity: identity,
      scopes: t.scope ?? old?.scopes ?? "", expires: Date().addingTimeInterval(t.expires_in))
  }

  static func exchange(_ grant: Grant, known: Registration?) async throws -> Session {
    try await tokens(
      [
        "grant_type": "authorization_code", "code": grant.code,
        "redirect_uri": grant.attempt.redirect,
        "code_verifier": grant.attempt.verifier,
      ], client: grant.client, nonce: grant.attempt.nonce, known: known)
  }

  static func revoke(_ session: Session) async throws {
    let (_, response) = try await http.data(
      for: form(
        "https://auth.openai.com/api/accounts/oauth/revoke",
        [
          "client_id": session.registration.client, "token": session.refresh,
          "token_type_hint": "refresh_token",
        ]))
    try check(response)
  }

  // Plan operations are serialised by the app's single task owner.
  static func authorized(_ path: String) async throws -> URLRequest {
    guard var session: Session = try Vault.read("session"), session.allowed else {
      throw PlanError.access
    }
    if session.expires.timeIntervalSinceNow < 90 {
      session = try await tokens(
        ["grant_type": "refresh_token", "refresh_token": session.refresh],
        client: session.registration.client, nonce: nil, known: session.registration, old: session)
      try Vault.save(session, as: "session")
      guard session.allowed else { throw PlanError.access }
    }
    var req = URLRequest(url: URL(string: Attempt.resource + path)!)
    req.setValue("Bearer " + session.access, forHTTPHeaderField: "Authorization")
    return req
  }

  static func models() async throws -> [Model] {
    let catalog: Catalog = try await get(authorized("/models"))
    let visible = catalog.models.filter { $0.visibility == "list" && !$0.slug.isEmpty }
    guard !visible.isEmpty else { throw PlanError.access }
    return visible
  }

  static func suggest(_ request: GuideRequest, model: String) async throws -> String {
    var req = try await authorized("/responses")
    req.httpMethod = "POST"
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
    let prompt = request.prompt
    req.httpBody = try JSONSerialization.data(
      withJSONObject: [
        "model": model, "stream": true, "store": false,
        "instructions": request.instructions,
        "input": [["role": "user", "content": request.command]],
      ] as [String: Any])
    let (stream, response) = try await http.bytes(for: req)
    defer { stream.task.cancel() }
    try check(response)
    var size = 0
    for try await line in stream.lines {
      try Task.checkCancellation()
      size += line.utf8.count
      guard size < 2_000_000 else { throw PlanError.reply }
      guard line.hasPrefix("data:") else { continue }
      if let text = try completed(Data(line.dropFirst(5).utf8)) {
        if text.trimmingCharacters(in: .whitespacesAndNewlines) == "UNSUPPORTED" {
          throw PlanError.unsupported
        }
        guard case .suggestion(let verified) = request.reply(original: prompt, result: text) else {
          throw PlanError.mismatch
        }
        return verified
      }
    }
    throw PlanError.reply
  }

  static func completed(_ data: Data) throws -> String? {
    guard let event = try JSONSerialization.jsonObject(with: data) as? [String: Any],
      let type = event["type"] as? String
    else { throw PlanError.reply }
    if ["error", "response.failed", "response.incomplete"].contains(type) { throw PlanError.reply }
    guard type == "response.completed" else { return nil }
    guard let response = event["response"] as? [String: Any],
      response["status"] as? String == "completed",
      let output = response["output"] as? [[String: Any]]
    else { throw PlanError.reply }
    let messages = output.filter { $0["type"] as? String != "reasoning" }
    guard messages.count == 1, let message = messages.first,
      message["type"] as? String == "message",
      message["role"] as? String == "assistant", let parts = message["content"] as? [[String: Any]],
      parts.count == 1, parts[0]["type"] as? String == "output_text",
      let text = parts[0]["text"] as? String
    else { throw PlanError.reply }
    return text
  }
}
