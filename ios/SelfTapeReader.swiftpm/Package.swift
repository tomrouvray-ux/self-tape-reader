// swift-tools-version: 5.9

// Open this folder (SelfTapeReader.swiftpm) in Xcode on a Mac, pick your Apple ID as the team,
// plug in your iPhone and press Run. See ../README.md for the steps.

import PackageDescription
import AppleProductTypes

let package = Package(
    name: "Self-Tape Reader",
    platforms: [
        .iOS("17.0")
    ],
    products: [
        .iOSApplication(
            name: "Self-Tape Reader",
            targets: ["AppModule"],
            bundleIdentifier: "com.tomrouvray.selftapereader",
            displayVersion: "1.0",
            bundleVersion: "1",
            appIcon: .asset("AppIcon"),
            accentColor: .presetColor(.orange),
            supportedDeviceFamilies: [
                .pad,
                .phone
            ],
            supportedInterfaceOrientations: [
                .portrait,
                .landscapeRight,
                .landscapeLeft,
                .portraitUpsideDown(.when(deviceFamilies: [.pad]))
            ],
            capabilities: [
                .camera(purposeString: "The camera films your self-tape."),
                .microphone(purposeString: "The microphone hears your lines so the reader comes in on cue, and records your voice on the tape."),
                .speechRecognition(purposeString: "Speech recognition follows your lines on this iPhone so the reader knows when you have finished."),
                .photoLibraryAdd(purposeString: "Lets you save a take to Photos from the share sheet.")
            ]
        )
    ],
    targets: [
        .executableTarget(
            name: "AppModule",
            path: "."
        )
    ]
)
