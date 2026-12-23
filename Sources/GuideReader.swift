import SwiftUI
import WebKit

// Isolate the reader from Safari sessions. Only public guide article URLs can open.
@MainActor final class GuideReader: NSObject, ObservableObject, WKNavigationDelegate {
  @Published var status = "Loading guide…"
  @Published var ready = false
  let view: WKWebView
  private var expected: URL?
  private var generation = UUID()
  static let start = URL(string: "https://support.apple.com/en-au/guide/iphone/iph2c21a3c88/ios")!
  override init() {
    let config = WKWebViewConfiguration()
    config.websiteDataStore = .nonPersistent()
    config.mediaTypesRequiringUserActionForPlayback = .all
    view = WKWebView(frame: .zero, configuration: config)
    super.init()
    view.navigationDelegate = self
    view.allowsLinkPreview = false
  }
  static func allowed(_ url: URL) -> Bool {
    url.scheme == "https" && url.host == "support.apple.com" && url.port == nil &&
    url.user == nil && url.password == nil && url.query == nil &&
    url.path.range(of: #"^/(en-(au|us)/)?guide/iphone/([a-z0-9-]+/)?[a-z0-9-]+/(27/)?ios(/27)?/?$"#, options: .regularExpression) != nil
  }
  // Apple may canonicalise the locale, slug or OS version during navigation.
  private static func articleID(_ url: URL) -> String? {
    guard allowed(url), let component = url.pathComponents.compactMap({ $0.split(separator: "-").last.map(String.init) }).first(where: {
      $0.range(of: #"^iph[a-z0-9]{6,}$"#, options: .regularExpression) != nil
    }) else { return nil }
    return component
  }
  func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
               decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
    guard action.targetFrame?.isMainFrame == true, action.request.httpMethod == "GET",
          let url = action.request.url, Self.allowed(url) else { decisionHandler(.cancel); return }
    decisionHandler(.allow)
  }
  func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
    generation = UUID()
    ready = false
    status = "Loading guide…"
  }
  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    ready = webView.url.map(Self.allowed) == true
    if let expected {
      let identifier = Self.articleID(expected)
      let sameArticle = expected == webView.url || (identifier != nil && identifier == webView.url.flatMap(Self.articleID))
      status = ready && sameArticle && !(webView.title ?? "").isEmpty ? "Article opened" : "Check the article"
    } else { status = ready ? "Guide ready" : "Check the article" }
    expected = nil
  }
  func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
    status = "Couldn’t load this article. Try again."
    expected = nil
    ready = false
  }
  func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
    self.webView(webView, didFailProvisionalNavigation: navigation, withError: error)
  }
  func run(_ command: String) async {
    guard ready, let original = view.url, Self.allowed(original), GuideRequest.validText(command) != nil else { return }
    let id = generation
    let words = Navigation.clean(command)
    ready = false
    defer { if generation == id && expected == nil { ready = true } }
    if ["scroll down", "scroll up", "page down", "page up"].contains(words) {
      let scroll = view.scrollView
      let y = scroll.contentOffset.y
      let minY = -scroll.adjustedContentInset.top
      let maxY = max(minY, scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom)
      let distance = scroll.bounds.height * (words.hasSuffix("down") ? 0.72 : -0.72)
      scroll.setContentOffset(CGPoint(x: 0, y: min(maxY, max(minY, y + distance))), animated: false)
      status = (scroll.contentOffset.y - y) * distance > 0 ? "Page moved" : "End of page"
      return
    }
    guard let prefix = ["tap ", "open ", "find ", "show me "].first(where: words.hasPrefix),
          words.count <= 100 else { status = "Say find, open or scroll."; return }
    let link = prefix == "open " || prefix == "tap "
    let topic = String(words.dropFirst(prefix.count))
    // Pass the transcript as data. Only headings and unambiguous article links qualify.
    let script = #"""
    const root = document.querySelector('#article-section') || document.querySelector('main') || document.querySelector('article');
    const blocked = () => document.hidden || [...document.querySelectorAll('dialog[open],[aria-modal=true]')]
      .some(el=>el.getClientRects().length && !el.closest('[hidden],[inert],[aria-hidden=true]') &&
        getComputedStyle(el).visibility==='visible');
    if (!root || blocked()) return 'blocked';
    const tokens = text => (text.toLowerCase().match(/[a-z0-9]+/g)||[])
      .filter(t=>!['a','the','in','on','for','and','to','of','with','use','iphone'].includes(t))
      .map(t=>['number','numbered','numbers'].includes(t)?'number':t);
    const wanted = tokens(topic);
    if(!wanted.length) return '';
    const nodes = [...root.querySelectorAll(link?'a[href]':'h2,h3,h4')].filter(n=>{
      if(!n.getClientRects().length || n.closest('[hidden],[inert],[aria-hidden=true],[download],[target],[ping]'))return false;
      const label = tokens(n.innerText);
      return wanted.every(t=>label.includes(t));
    });
    if(!nodes.length)return 'missing';
    if(nodes.length>1 && (!link || new Set(nodes.map(n=>n.href)).size>1))return 'multiple';
    const n=nodes[0], href=n.href, label=n.innerText;
    n.scrollIntoView({block:'center',behavior:'instant'});
    await new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(r)));
    const box=n.getClientRects()[0];
    if(blocked() || label!==n.innerText || !box || !n.contains(document.elementFromPoint(box.x+box.width/2,box.y+box.height/2)) || n.href!==href)return 'covered';
    return link ? href : 'located';
    """#
    let result = try? await view.callAsyncJavaScript(script, arguments:["topic":topic,"link":link], in:nil, contentWorld:.defaultClient) as? String
    guard id == generation, view.url == original, UIApplication.shared.applicationState == .active else { return }
    if let message = ["missing":"No matching heading or link.", "multiple":"Please name a more specific match.",
                      "blocked":"The guide isn’t available yet.", "covered":"The match is covered."][result ?? ""] {
      status = message
      return
    }
    if result == nil { status = "Page inspection failed."; return }
    if !link, result == "located" { status = "Section found"; return }
    guard link, let result, let url = URL(string: result), Self.allowed(url), url.fragment == nil, url.path != original.path else {
      status = "Couldn’t verify one visible match."; return
    }
    expected = url
    view.load(URLRequest(url:url))
  }
}

private struct GuidePage: UIViewRepresentable {
  let reader: GuideReader
  func makeUIView(context: Context) -> WKWebView {
    reader.view.load(URLRequest(url: GuideReader.start))
    return reader.view
  }
  func updateUIView(_ uiView: WKWebView, context: Context) {}
}

struct GuidePanel: View {
  @FocusState private var editing: Bool
  @StateObject private var reader = GuideReader()
  @StateObject private var speech = Voice()
  @Environment(\.dismiss) private var dismiss
  @Environment(\.scenePhase) private var phase
  var body: some View {
    VStack {
      HStack {
        Button("Restart") { reader.view.load(URLRequest(url: GuideReader.start)) }
        Spacer()
        Button("Done") { dismiss() }
      }
      Text(speech.error ?? reader.status).font(.caption)
      HStack {
        TextField("Find, open or scroll", text: $speech.text).textFieldStyle(.roundedBorder).focused($editing)
          .disabled(speech.listening || speech.requesting || speech.finishing)
        Button("Go") { submit() }.disabled(!reader.ready || speech.listening || speech.finishing || speech.requesting)
        Button(speech.listening ? "Cancel" : "Talk") {
          if speech.listening { speech.stop() } else { Task { await speech.start(autoFinish:true) } }
        }.disabled(!reader.ready || speech.requesting || speech.finishing)
      }
      GuidePage(reader:reader)
    }.padding()
    .onChange(of: speech.completed) { _, token in if token != nil { submit() } }
    .onChange(of: phase) { _, state in if state == .background { speech.stop() } }
    .onDisappear { speech.stop(); reader.view.stopLoading() }
  }
  private func submit() {
    editing = false
    let command = speech.text
    speech.text = ""
    Task { if phase == .active { await reader.run(command) } }
  }
}
