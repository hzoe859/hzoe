import UIKit
import WebKit

// 九日App iOS 壳
//
// 只做一件事：用 WKWebView 打开线上 https://couple.woshidongxiansheng.com/app
// 服务端在该路由注入 window.__NATIVE_APP__=true，前端据此启用
// 「设备令牌免密登录」「闲置不自动登出」等原生 App 专属行为。
//
// 因此这个壳不需要任何 Cordova 插件，也不需要把 web 资源打进包里 ——
// 前端永远是最新的线上版本，改功能不用重新打包。
//
// 注意：不要设置 WKAppBoundDomains。
// 一旦设置，WKWebView 会启用 App-Bound Domains 限制，
// localStorage 等存储会被隔离，免密登录的设备令牌就存不下来了。

@main
class AppDelegate: UIResponder, UIApplicationDelegate {

    var window: UIWindow?

    // iOS 26 起 UIKit 强制要求场景生命周期。
    // 这里用编程式指定 delegateClass，而不是在 Info.plist 里写类名字符串 ——
    // 字符串方式要靠 ObjC runtime 按 "模块名.类名" 查找，Swift 类容易踩坑。
    func application(_ application: UIApplication,
                     configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: "Default Configuration",
                                                sessionRole: connectingSceneSession.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }
}

class WebViewController: UIViewController, WKNavigationDelegate, WKUIDelegate {

    private let startURL = URL(string: "https://couple.woshidongxiansheng.com/app")!

    private var webView: WKWebView!
    private var progressView: UIProgressView!
    private var failView: UIView!
    private var failLabel: UILabel!

    // 基础 UA：与 Safari on iPhone 保持一致的格式。
    // 直接写死而不去读 WKWebView.defaultUserAgent，
    // 因为后者是 iOS 16 才有的 API，部署目标 15.0 时不可用。
    private static let baseUserAgent =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) "
        + "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"

    override func viewDidLoad() {
        super.viewDidLoad()

        view.backgroundColor = UIColor(red: 1.0, green: 0.96, blue: 0.97, alpha: 1.0)

        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.suppressesIncrementalRendering = false
        config.preferences.javaScriptCanOpenWindowsAutomatically = true

        webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.scrollView.contentInsetAdjustmentBehavior = .always
        webView.backgroundColor = view.backgroundColor
        webView.isOpaque = false
        // 追加自定义 UA 后缀（便于服务端/前端识别这是原生壳）。
        // 不用 WKWebView.defaultUserAgent —— 那是 iOS 16 才有的 API，
        // 部署目标 15.0 时编译器会报 "has no member"。
        webView.customUserAgent = Self.baseUserAgent + " JiuriApp/1.1.0"

        progressView = UIProgressView(progressViewStyle: .bar)
        progressView.translatesAutoresizingMaskIntoConstraints = false
        progressView.progressTintColor = UIColor(red: 1.0, green: 0.42, blue: 0.62, alpha: 1.0)
        progressView.trackTintColor = .clear

        failView = UIView()
        failView.backgroundColor = view.backgroundColor
        failView.isHidden = true

        failLabel = UILabel()
        failLabel.text = "网络不太顺畅 😢\n请检查网络后点击重试"
        failLabel.numberOfLines = 0
        failLabel.textAlignment = .center
        failLabel.textColor = UIColor(red: 1.0, green: 0.42, blue: 0.62, alpha: 1.0)
        failLabel.font = .systemFont(ofSize: 15)
        failLabel.translatesAutoresizingMaskIntoConstraints = false

        let retryBtn = UIButton(type: .system)
        retryBtn.setTitle("重新加载", for: .normal)
        retryBtn.setTitleColor(.white, for: .normal)
        retryBtn.titleLabel?.font = .systemFont(ofSize: 16, weight: .semibold)
        retryBtn.backgroundColor = UIColor(red: 1.0, green: 0.42, blue: 0.62, alpha: 1.0)
        retryBtn.layer.cornerRadius = 20
        retryBtn.translatesAutoresizingMaskIntoConstraints = false
        retryBtn.addTarget(self, action: #selector(retryTapped), for: .touchUpInside)

        view.addSubview(webView)
        view.addSubview(progressView)
        view.addSubview(failView)
        failView.addSubview(failLabel)
        failView.addSubview(retryBtn)

        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            progressView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            progressView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            progressView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            progressView.heightAnchor.constraint(equalToConstant: 2),

            failView.topAnchor.constraint(equalTo: view.topAnchor),
            failView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            failView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            failView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            failLabel.centerXAnchor.constraint(equalTo: failView.centerXAnchor),
            failLabel.centerYAnchor.constraint(equalTo: failView.centerYAnchor, constant: -30),

            retryBtn.centerXAnchor.constraint(equalTo: failView.centerXAnchor),
            retryBtn.topAnchor.constraint(equalTo: failLabel.bottomAnchor, constant: 20),
            retryBtn.widthAnchor.constraint(equalToConstant: 130),
            retryBtn.heightAnchor.constraint(equalToConstant: 40)
        ])

        loadStartURL()
    }

    @objc private func retryTapped() {
        failView.isHidden = true
        loadStartURL()
    }

    private func loadStartURL() {
        var request = URLRequest(url: startURL)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        webView.load(request)
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        failView.isHidden = true
        progressView.isHidden = false
        progressView.progress = 0
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        progressView.isHidden = true
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        showFail()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        showFail()
    }

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        // 站外链接用系统浏览器打开，站内继续在 WebView 里
        if let url = navigationAction.request.url,
           let host = url.host,
           !host.contains("woshidongxiansheng.com"),
           navigationAction.navigationType == .linkActivated {
            UIApplication.shared.open(url)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    private func showFail() {
        progressView.isHidden = true
        failView.isHidden = false
    }

    // MARK: - WKUIDelegate（JS 弹窗 + 新窗口）

    func webView(_ webView: WKWebView,
                 createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil {
            webView.load(navigationAction.request)
        }
        return nil
    }

    func webView(_ webView: WKWebView,
                 runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping () -> Void) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "好", style: .default) { _ in completionHandler() })
        present(alert, animated: true, completion: nil)
    }

    func webView(_ webView: WKWebView,
                 runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (Bool) -> Void) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in completionHandler(false) })
        alert.addAction(UIAlertAction(title: "确定", style: .default) { _ in completionHandler(true) })
        present(alert, animated: true, completion: nil)
    }
}
