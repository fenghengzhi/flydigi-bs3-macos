import Foundation

var mainAppURL = Bundle.main.bundleURL.standardizedFileURL
for _ in 0..<4 {
    mainAppURL.deleteLastPathComponent()
}

guard mainAppURL.pathExtension == "app" else {
    exit(EXIT_FAILURE)
}

let launcher = Process()
launcher.executableURL = URL(fileURLWithPath: "/usr/bin/open")
launcher.arguments = ["-g", mainAppURL.path, "--args", "--background"]

do {
    try launcher.run()
    launcher.waitUntilExit()
    exit(launcher.terminationStatus)
} catch {
    exit(EXIT_FAILURE)
}
