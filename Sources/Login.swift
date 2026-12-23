import CryptoKit
import Foundation
import Network

enum PlanError: String, Error, LocalizedError {
  case unsupported = "ChatGPT couldn’t identify one supported action. Name the app and the task."
  case mismatch = "The suggestion didn’t match the request. No action was taken."
  case callback = "Sign-in didn’t return to this phone. Start again."
  case denied = "Sign-in was cancelled or access wasn’t granted."
  case account = "Couldn’t verify the ChatGPT account. Sign in again."
  case access =
    "ChatGPT plan access wasn’t granted. Check eligibility and app permissions in ChatGPT."
  case limit = "Usage limit reached. Check app limits in ChatGPT settings."
  case network = "ChatGPT didn’t respond successfully. Check the connection and try again."
  case storage = "Couldn’t access the iPhone Keychain. Unlock your phone and try again."
  case reply = "I couldn’t verify that suggestion. Try one task with an explicit destination."
  var errorDescription: String? { rawValue }
}

extension Data {
  var url64: String {
    base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(
      of: "/", with: "_"
    ).replacingOccurrences(of: "=", with: "")
  }
  init?(url64 text: String) {
    let padded =
      text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
      + String(repeating: "=", count: (4 - text.utf8.count % 4) % 4)
    self.init(base64Encoded: padded)
  }
}

struct Attempt {
  static let resource = "https://api.openai.com/v1"
  static let scopes =
    "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct"
  let state = UUID().uuidString
  let nonce = UUID().uuidString
  let verifier = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0).url64 }
  let port: UInt16
  let hostID: String
  let previous: String?
  let deadline = ContinuousClock.now.advanced(by: .seconds(600))
  var authority: String { "127.0.0.1:\(port)" }
  var redirect: String { "http://" + authority + "/auth/callback" }
  var url: URL {
    var parts = URLComponents(string: "https://auth.openai.com/api/accounts/authorize")!
    var params = [
      "client_id": previous ?? "dynamic_agent_client", "ext_agent_host_id": hostID,
      "response_type": "code", "redirect_uri": redirect, "scope": Self.scopes,
      "resource": Self.resource, "state": state, "nonce": nonce, "code_challenge_method": "S256",
      "code_challenge": Data(SHA256.hash(data: Data(verifier.utf8))).url64,
    ]
    if previous == nil { params["agent_name_hint"] = "Leodive Community" }
    parts.queryItems = params.map { URLQueryItem(name: $0.key, value: $0.value) }
    return parts.url!
  }

  func parse(_ raw: String) -> Result<Grant, PlanError>? {
    let lines = raw.components(separatedBy: "\r\n")
    let hosts = lines.dropFirst().filter { $0.lowercased().hasPrefix("host:") }
    guard hosts.count == 1,
      String(hosts[0].dropFirst(5)).trimmingCharacters(in: .whitespaces) == authority,
      let line = lines.first
    else { return nil }
    let words = line.split(separator: " ")
    guard words.count == 3, words[0] == "GET", words[1].hasPrefix("/auth/callback?"),
      let u = URLComponents(string: String(words[1])), u.fragment == nil,
      let fields = u.queryItems, Set(fields.map(\.name)).count == fields.count
    else { return nil }
    func field(_ name: String) -> String? { fields.first { $0.name == name }?.value }
    guard field("state") == state, ContinuousClock.now < deadline else { return nil }
    guard !fields.contains(where: { $0.name == "error" }),
      let code = field("code"), !code.isEmpty, let client = field("client_id") ?? previous,
      !client.isEmpty, client != "dynamic_agent_client", previous == nil || client == previous
    else { return .failure(.denied) }
    return .success(Grant(client: client, code: code, attempt: self))
  }
}
struct Grant { let client: String, code: String, attempt: Attempt }

/// One short-lived IPv4 loopback listener per attempt. All callbacks run on main.
@MainActor final class LoginReceiver {
  private var listener: NWListener?
  private var attempt: Attempt?
  private var peers = [ObjectIdentifier: NWConnection]()
  private var timeout: Task<Void, Never>?
  func stop() {
    timeout?.cancel()
    listener?.cancel()
    listener = nil
    attempt = nil
    for peer in peers.values { peer.cancel() }
    peers.removeAll()
  }
  func start(
    host: String, previous: String?, ready: @escaping (Attempt) -> Void,
    finish: @escaping (Result<Grant, PlanError>) -> Void
  ) throws {
    stop()
    let parameters = NWParameters.tcp
    parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
    parameters.requiredInterfaceType = .loopback
    let server = try NWListener(using: parameters)
    listener = server
    server.stateUpdateHandler = { [weak self, weak server] status in
      MainActor.assumeIsolated {
        guard let self, let server, self.listener === server else { return }
        switch status {
        case .ready:
          guard let port = server.port, self.attempt == nil else { return }
          let request = Attempt(port: port.rawValue, hostID: host, previous: previous)
          self.attempt = request
          ready(request)
        case .failed:
          self.stop()
          finish(.failure(.callback))
        default: break
        }
      }
    }
    server.newConnectionHandler = { [weak self, weak server] peer in
      MainActor.assumeIsolated {
        guard let self, let server, self.listener === server, self.peers.count < 8 else {
          peer.cancel()
          return
        }
        let id = ObjectIdentifier(peer)
        self.peers[id] = peer
        peer.start(queue: .main)
        self.read(peer, Data(), finish)
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self, weak peer] in
          peer?.cancel()
          self?.peers.removeValue(forKey: id)
        }
      }
    }
    server.start(queue: .main)
    timeout = Task { [weak self] in
      do { try await Task.sleep(for: .seconds(600)) } catch { return }
      self?.stop()
      finish(.failure(.callback))
    }
  }
  private func read(
    _ peer: NWConnection, _ buffer: Data, _ finish: @escaping (Result<Grant, PlanError>) -> Void
  ) {
    peer.receive(minimumIncompleteLength: 1, maximumLength: 16384) {
      [weak self] data, _, done, error in
      MainActor.assumeIsolated {
        guard let self, let request = self.attempt, self.peers[ObjectIdentifier(peer)] != nil,
          let data, error == nil, buffer.count + data.count <= 32768
        else {
          peer.cancel()
          return
        }
        let bytes = buffer + data
        guard let end = bytes.range(of: Data("\r\n\r\n".utf8)) else {
          if !done { self.read(peer, bytes, finish) } else { peer.cancel() }
          return
        }
        let result = request.parse(String(decoding: bytes[..<end.lowerBound], as: UTF8.self))
        let message = result == nil ? "Invalid request" : "Return to Leodive Community."
        let response =
          "HTTP/1.1 " + (result == nil ? "400 Bad Request" : "200 OK")
          + "\r\nContent-Type: text/plain\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nContent-Length: \(message.utf8.count)\r\nConnection: close\r\n\r\n"
          + message
        self.peers.removeValue(forKey: ObjectIdentifier(peer))
        peer.send(
          content: Data(response.utf8), completion: .contentProcessed { _ in peer.cancel() })
        if let result {
          self.stop()
          finish(result)
        }
      }
    }
  }
}
