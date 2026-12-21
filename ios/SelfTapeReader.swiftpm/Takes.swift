import UIKit
import AVFoundation
import AVKit

/// Takes stay inside the app (Documents/Takes) until you choose to save or send one.
/// The page keeps the list; the app only holds the video files.
enum Takes {
    static var folder: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("Takes", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// A file name from the page, kept inside the Takes folder.
    static func url(_ file: String) -> URL? {
        let name = (file as NSString).lastPathComponent
        guard !name.isEmpty, name != ".", name != ".." else { return nil }
        let url = folder.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Moves a finished recording into the Takes folder and returns its new place.
    static func keep(_ tmp: URL) -> URL? {
        let dest = folder.appendingPathComponent(tmp.lastPathComponent)
        try? FileManager.default.removeItem(at: dest)
        do { try FileManager.default.moveItem(at: tmp, to: dest); return dest } catch { return nil }
    }

    /// A small JPEG of the first second, as base64, for the take list.
    static func thumbnail(_ url: URL, done: @escaping (String) -> Void) {
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 480, height: 480)
        gen.generateCGImageAsynchronously(for: CMTime(seconds: 0.5, preferredTimescale: 600)) { image, _, _ in
            guard let image, let data = UIImage(cgImage: image).jpegData(compressionQuality: 0.6) else { return done("") }
            done(data.base64EncodedString())
        }
    }

    static func size(_ url: URL) -> Int {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
    }

    static func play(_ file: String, from vc: UIViewController, emit: ([String: Any]) -> Void) {
        guard let url = url(file) else { return emit(["type": "takeError", "message": "That take's video is missing from the iPhone."]) }
        AudioSetup.configure()
        let player = AVPlayerViewController()
        player.player = AVPlayer(url: url)
        player.modalPresentationStyle = .fullScreen
        // Present from whatever is on top, so an open sheet doesn't block it.
        var top = vc
        while let shown = top.presentedViewController { top = shown }
        top.present(player, animated: true) { player.player?.play() }
    }

    /// The share sheet: Save Video puts it in Photos; Files, Mail and AirDrop work too.
    static func share(_ file: String, name: String, from vc: UIViewController) {
        guard let url = url(file) else { return }
        var item = url
        let clean = name.replacingOccurrences(of: "/", with: "-").trimmingCharacters(in: .whitespaces)
        if !clean.isEmpty {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let named = dir.appendingPathComponent(clean.hasSuffix(".mp4") ? clean : clean + ".mp4")
            if (try? FileManager.default.linkItem(at: url, to: named)) != nil
                || (try? FileManager.default.copyItem(at: url, to: named)) != nil { item = named }
        }
        let sheet = UIActivityViewController(activityItems: [item], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = vc.view
        sheet.popoverPresentationController?.sourceRect = CGRect(x: vc.view.bounds.midX, y: vc.view.bounds.midY, width: 1, height: 1)
        vc.present(sheet, animated: true)
    }

    static func delete(_ file: String) {
        if let url = url(file) { try? FileManager.default.removeItem(at: url) }
    }
}
