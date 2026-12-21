import SwiftUI

// The app shows the Self-Tape Reader web page and gives it Apple's own speech recognition,
// voices and camera, which work far better on iPhone than Safari's versions.
@main
struct SelfTapeReaderApp: App {
    var body: some Scene {
        WindowGroup {
            ReaderView()
                .ignoresSafeArea()
        }
    }
}

struct ReaderView: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> ReaderViewController { ReaderViewController() }
    func updateUIViewController(_ controller: ReaderViewController, context: Context) {}
}
