import AppKit

@main
struct ReelFrameApplication {
    @MainActor
    static func main() {
        let application = NSApplication.shared
        let studio = Studio()
        application.setActivationPolicy(.regular)
        application.delegate = studio
        withExtendedLifetime(studio) { application.run() }
    }
}
