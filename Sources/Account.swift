import SafariServices
import SwiftUI

struct BrowserLink: Identifiable {
  let url: URL
  let id = UUID()
}
struct SignInBrowser: UIViewControllerRepresentable {
  let url: URL
  func makeUIViewController(context: Context) -> SFSafariViewController {
    SFSafariViewController(url: url)
  }
  func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

@MainActor final class Account: ObservableObject {
  @Published var browser: BrowserLink?
  @Published var busy = false
  @Published var connected = false
  @Published var hasSession = false
  @Published var model = ""
  @Published var models = [Model]()
  @Published var notice: String?
  @Published var welcome = false
  @Published var suggestion: String?
  @Published var prompting = false
  private let receiver = LoginReceiver()
  private var signingIn = false
  private var task: Task<Void, Never>?

  func perform(_ job: @escaping () async throws -> Void) {
    guard !busy else { return }
    busy = true
    notice = nil
    task = Task {
      defer {
        busy = false
        prompting = false
        task = nil
      }
      do { try await job() } catch {
        notice =
          Task.isCancelled ? "Request cancelled." : ((error as? PlanError) ?? .network).rawValue
      }
    }
  }

  @Published private(set) var restoring = false
  func restore() {
    guard !busy else { return }
    restoring = true
    perform { [self] in
      defer { restoring = false }
      guard let session: Session = try Vault.read("session") else { return }
      hasSession = true
      guard session.allowed else { throw PlanError.access }
      try await loadModels()
    }
  }
  func loadModels() async throws {
    models = try await PlanAPI.models()
    model = models[0].slug
    connected = true
    if !UserDefaults.standard.bool(forKey: "welcomeShown") { welcome = true }
  }
  func signIn(new: Bool = false) {
    guard !busy, !hasSession else { return }
    notice = nil
    signingIn = true
    busy = true
    do {
      let known: Registration? = new ? nil : try Vault.read("registration")
      try receiver.start(host: Vault.hostID(), previous: known?.client) { [weak self] request in
        self?.browser = BrowserLink(url: request.url)
      } finish: { [weak self] grant in
        guard let self, self.signingIn else { return }
        self.signingIn = false
        self.browser = nil
        self.busy = false
        self.perform {
          let session = try await PlanAPI.exchange(grant.get(), known: known)
          try Vault.save(session.registration, as: "registration")
          try Vault.save(session, as: "session")
          self.hasSession = true
          guard session.allowed else { throw PlanError.access }
          try await self.loadModels()
        }
      }
    } catch {
      cancelLogin()
      notice = ((error as? PlanError) ?? .callback).rawValue
    }
  }
  func cancelLogin() {
    guard signingIn else { return }
    receiver.stop()
    signingIn = false
    busy = false
    browser = nil
  }
  func signOut() {
    perform { [self] in
      if let session: Session = try Vault.read("session") {
        do { try await PlanAPI.revoke(session) } catch {
          notice = "Couldn’t confirm revocation. Disconnect this app in ChatGPT settings."
        }
      }
      try Vault.clear("session")
      hasSession = false
      connected = false
      model = ""
      models = []
      suggestion = nil
    }
  }

  func send(_ text: String) {
    guard connected, !busy, let request = GuideRequest(text),
      models.contains(where: { $0.slug == model })
    else { return }
    suggestion = nil
    prompting = true
    perform { [self] in
      let response = try await PlanAPI.suggest(request, model: model)
      try Task.checkCancellation()
      suggestion = response
    }
  }
  func cancelRequest() { if prompting { task?.cancel() } }
}
