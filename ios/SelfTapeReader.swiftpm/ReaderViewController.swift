import UIKit
import WebKit
import AVFoundation

/// Hosts the web app and answers its requests for speech, voices and the camera.
/// The page sends {cmd: ...} messages to "reader"; replies go back through window.__nativeEmit({type: ...}).
final class ReaderViewController: UIViewController, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    static let appURL = URL(string: "https://tomrouvray-ux.github.io/self-tape-reader/")!

    private var webView: WKWebView!
    private let previewView = PreviewView()
    private lazy var speech = SpeechEngine { [weak self] in self?.emit($0) }
    private lazy var voice = VoiceEngine { [weak self] in self?.emit($0) }
    private lazy var camera = CameraEngine(previewView: previewView, speech: speech) { [weak self] in self?.emit($0) }
    private var downloads: [ObjectIdentifier: URL] = [:]

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        AudioSetup.configure()

        // The camera preview sits behind the page; the page goes see-through on the Record tab.
        previewView.frame = view.bounds
        previewView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(previewView)

        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.websiteDataStore = .default()
        config.userContentController.add(WeakMessageHandler(self), name: "reader")

        webView = WKWebView(frame: view.bounds, configuration: config)
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.allowsBackForwardNavigationGestures = false
        webView.navigationDelegate = self
        webView.uiDelegate = self
        if #available(iOS 16.4, *) { webView.isInspectable = true }
        view.addSubview(webView)
        webView.load(URLRequest(url: Self.appURL))

        UIApplication.shared.isIdleTimerDisabled = true
        NotificationCenter.default.addObserver(self, selector: #selector(audioInterrupted(_:)),
                                               name: AVAudioSession.interruptionNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(wentAway),
                                               name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(cameBack),
                                               name: UIApplication.willEnterForegroundNotification, object: nil)
    }

    // Back after a few minutes away: reload the page so website updates arrive without closing the app.
    private var awaySince: Date?
    @objc private func wentAway() { awaySince = Date() }
    @objc private func cameBack() {
        defer { awaySince = nil }
        guard let since = awaySince, Date().timeIntervalSince(since) > 180 else { return }
        camera.stop()
        voice.stop()
        webView.reload()
    }

    override var prefersStatusBarHidden: Bool { false }
    override var preferredStatusBarStyle: UIStatusBarStyle { .default }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: nil) { [weak self] _ in self?.camera.updateOrientation() }
    }

    @objc private func audioInterrupted(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              AVAudioSession.InterruptionType(rawValue: raw) == .ended else { return }
        AudioSetup.configure()
        speech.resumeAfterInterruption()
    }

    // MARK: Page -> app

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let cmd = body["cmd"] as? String else { return }
        switch cmd {
        case "srStart":
            speech.start(id: body.int("id"), language: body["lang"] as? String ?? "en-GB")
        case "srContext":
            speech.context(id: body.int("id"), text: body["text"] as? String ?? "")
        case "srStop":
            speech.stop(id: body.int("id"))
        case "voices":
            emit(["type": "voices", "list": voice.voiceList()])
        case "speak":
            voice.speak(id: body.int("id"), text: body["text"] as? String ?? "",
                        voiceId: body["voice"] as? String ?? "", language: body["lang"] as? String ?? "en-GB",
                        rate: body.double("rate", 1), volume: body.double("volume", 0.8))
        case "playClip":
            voice.playClip(id: body.int("id"), base64: body["data"] as? String ?? "",
                           rate: body.double("rate", 1), volume: body.double("volume", 0.8))
        case "stopSpeech":
            voice.stop()
        case "camStart":
            camera.start(front: body["front"] as? Bool ?? true, mirror: body["mirror"] as? Bool ?? true)
        case "camStop":
            camera.stop()
        case "camMirror":
            camera.setMirror(body["on"] as? Bool ?? true)
        case "recStart":
            camera.startRecording()
        case "recStop":
            camera.stopRecording()
        case "takePlay":
            Takes.play(body["file"] as? String ?? "", from: self) { [weak self] in self?.emit($0) }
        case "takeShare":
            Takes.share(body["file"] as? String ?? "", name: body["name"] as? String ?? "", from: self)
        case "takeDelete":
            Takes.delete(body["file"] as? String ?? "")
        default:
            break
        }
    }

    // MARK: App -> page

    private func emit(_ message: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: message),
              let json = String(data: data, encoding: .utf8) else { return }
        DispatchQueue.main.async { [weak self] in
            self?.webView.evaluateJavaScript("window.__nativeEmit && window.__nativeEmit(\(json))", completionHandler: nil)
        }
    }

    /// Which iPhone app build is running, so the page can show it in the listening log.
    static let build = 4

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        emit(["type": "app", "build": Self.build])
    }

    // MARK: Links and downloads

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if navigationAction.shouldPerformDownload { decisionHandler(.download); return }
        if let url = navigationAction.request.url, let scheme = url.scheme, scheme.hasPrefix("http"),
           url.host != Self.appURL.host, navigationAction.navigationType == .linkActivated {
            UIApplication.shared.open(url)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        decisionHandler(navigationResponse.canShowMIMEType ? .allow : .download)
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String,
                  completionHandler: @escaping (URL?) -> Void) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(suggestedFilename.isEmpty ? "download" : suggestedFilename)
        downloads[ObjectIdentifier(download)] = url
        completionHandler(url)
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let url = downloads.removeValue(forKey: ObjectIdentifier(download)) else { return }
        // Exports (CSV, backups, scripts) open the share sheet, so they can go to Files, Mail or AirDrop.
        let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = view
        sheet.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
        present(sheet, animated: true)
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        downloads.removeValue(forKey: ObjectIdentifier(download))
    }

    // Links that open a new window (target=_blank) go to Safari.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url { UIApplication.shared.open(url) }
        return nil
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
        present(alert, animated: true)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(false) })
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(true) })
        present(alert, animated: true)
    }

    // If the page fails to load (no signal on first launch), try again when tapped.
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let offline: Set<Int> = [NSURLErrorNotConnectedToInternet, NSURLErrorTimedOut, NSURLErrorCannotFindHost,
                                 NSURLErrorCannotConnectToHost, NSURLErrorNetworkConnectionLost, NSURLErrorDNSLookupFailed]
        let ns = error as NSError
        guard ns.domain == NSURLErrorDomain, offline.contains(ns.code) else { return }
        let html = """
        <html><head><meta name="viewport" content="width=device-width,initial-scale=1"></head>
        <body style="font:17px -apple-system;padding:40px 24px;text-align:center;background:#fff">
        <p>Self-Tape Reader needs an internet connection the first time it opens.</p>
        <p><a href="\(Self.appURL.absoluteString)" style="font-weight:600">Try again</a></p></body></html>
        """
        webView.loadHTMLString(html, baseURL: nil)
    }
}

/// Avoids a retain cycle between the web view's content controller and the view controller.
private final class WeakMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ target: WKScriptMessageHandler) { self.target = target }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}

enum AudioSetup {
    /// One audio set-up for everything: play the reader through the loudspeaker while listening and recording.
    static func configure() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playAndRecord, mode: .default,
                                 options: [.defaultToSpeaker, .allowBluetooth, .allowBluetoothA2DP])
        try? session.setActive(true)
    }
}

extension Dictionary where Key == String, Value == Any {
    func int(_ key: String) -> Int {
        if let v = self[key] as? Int { return v }
        if let v = self[key] as? Double { return Int(v) }
        return 0
    }
    func double(_ key: String, _ fallback: Double) -> Double {
        if let v = self[key] as? Double { return v }
        if let v = self[key] as? Int { return Double(v) }
        return fallback
    }
}
