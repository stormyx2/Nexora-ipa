import UIKit

@main
class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        // Run the integrity checks BEFORE any UI comes up. If anything fails
        // the app exits before the compass screen flashes — no screenshot of
        // a half-booted panel for an attacker to grep.
        IntegrityGuard.lockDown()

        window = UIWindow(frame: UIScreen.main.bounds)
        window?.rootViewController = CompassViewController()
        window?.makeKeyAndVisible()
        return true
    }
}
