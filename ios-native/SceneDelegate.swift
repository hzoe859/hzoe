import UIKit

// iOS 26 起 UIKit 强制要求场景生命周期。
// AppDelegate.application(_:configurationForConnecting:options:) 里
// 用 configuration.delegateClass = SceneDelegate.self 编程式指定本类，
// 因此 Info.plist 不需要写 UISceneDelegateClassName 字符串。
class SceneDelegate: UIResponder, UIWindowSceneDelegate {

    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
               options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }

        let window = UIWindow(windowScene: windowScene)
        window.backgroundColor = UIColor(red: 1.0, green: 0.96, blue: 0.97, alpha: 1.0)
        window.rootViewController = UINavigationController(rootViewController: WebViewController())
        window.makeKeyAndVisible()
        self.window = window
    }
}
