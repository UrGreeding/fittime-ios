import UIKit
import AVFoundation
import UserNotifications

@main
final class AppDelegate: UIResponder, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    var window: UIWindow?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        // 提示音和别的 App 的声音混着放：听歌、看视频不会被停掉
        try? AVAudioSession.sharedInstance().setCategory(.ambient, options: [.mixWithOthers])
        UNUserNotificationCenter.current().delegate = self
        // 小组件 / 锁屏上的按钮（iOS 17）：系统在 App 的进程里跑，App 没开着也会在后台叫起来
        AppActions.handler = { act in await AppState.shared.run(act) }
        let w = UIWindow(frame: UIScreen.main.bounds)
        w.backgroundColor = WebViewController.darkBg
        let web = WebViewController()
        AppState.shared.web = web
        let root = RootController(web: web)
        web.root = root
        w.rootViewController = root
        w.makeKeyAndVisible()
        window = w
        return true
    }

    // App 在前台时不弹通知：网页自己响
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([])
    }

    private var web: WebViewController? { AppState.shared.web }

    // 点通知：「休息够了」这条直接开始下一组
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        if response.actionIdentifier == UNNotificationDefaultActionIdentifier,
           let act = response.notification.request.content.userInfo["act"] as? String { web?.perform(act) }
        completionHandler()
    }

    // 小组件 / 锁屏上的按钮：fittime://action/...
    func application(_ app: UIApplication, open url: URL, options: [UIApplication.OpenURLOptionsKey: Any] = [:]) -> Bool {
        guard let act = Native.action(url) else { return false }
        web?.perform(act)
        return true
    }
}
