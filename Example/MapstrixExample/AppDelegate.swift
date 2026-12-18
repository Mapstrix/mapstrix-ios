import MapstrixNavigation
import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let config = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        config.delegateClass = SceneDelegate.self
        return config
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        // The token comes from Info.plist `MapstrixAccessToken`; Mapstrix.configure(accessToken:) also works.
        window = UIWindow(windowScene: scene)
        window?.rootViewController = StartViewController()
        window?.makeKeyAndVisible()
    }
}

/// Requests a London route and starts simulated navigation: Trafalgar Square -> Westminster Bridge
/// (pass through) -> Waterloo. Launch with MAPSTRIX_DEVICE_LOCATION=1 to follow the device's location instead
/// (on the simulator: `xcrun simctl location <device> start ...`), for example to test background guidance.
final class StartViewController: UIViewController, NavigationViewControllerDelegate {
    private let status = UILabel()
    private let button = UIButton(type: .system)

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        status.numberOfLines = 0
        status.textAlignment = .center
        status.font = .preferredFont(forTextStyle: .title3)
        button.setTitle("Start navigation", for: .normal)
        button.titleLabel?.font = .preferredFont(forTextStyle: .headline)
        button.addAction(UIAction { [weak self] _ in self?.start() }, for: .touchUpInside)
        let stack = UIStackView(arrangedSubviews: [status, button])
        stack.axis = .vertical
        stack.spacing = 20
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24),
        ])
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if status.text == nil { start() }
    }

    private static let useDeviceLocation = ProcessInfo.processInfo.environment["MAPSTRIX_DEVICE_LOCATION"] == "1"

    private func start() {
        status.text = "Requesting route…"
        let bridge = Waypoint(coordinate: CLLocationCoordinate2D(latitude: 51.5007, longitude: -0.1218), name: "Westminster Bridge")
        bridge.separatesLegs = false
        let options = NavigationRouteOptions(waypoints: [
            Waypoint(coordinate: CLLocationCoordinate2D(latitude: 51.5079, longitude: -0.128), name: "Trafalgar Square"),
            bridge,
            Waypoint(coordinate: CLLocationCoordinate2D(latitude: 51.5031, longitude: -0.1132), name: "Waterloo"),
        ])
        options.locale = Locale(identifier: "en_GB")
        Directions.shared.calculate(options) { [weak self] _, result in
            guard let self else { return }
            switch result {
            case .failure(let error):
                self.status.text = "Route failed: \(error.localizedDescription)"
            case .success(let response):
                self.status.text = nil
                let vc = NavigationViewController(for: response, routeIndex: 0, routeOptions: options,
                                                  navigationOptions: NavigationOptions(simulationMode: Self.useDeviceLocation ? .never : .always))
                vc.delegate = self
                self.present(vc, animated: true)
            }
        }
    }

    func navigationViewController(_ navigationViewController: NavigationViewController, didArriveAt waypoint: Waypoint) -> Bool {
        print("[example] arrive \(waypoint.name ?? "?")")
        return true
    }

    func navigationViewController(_ navigationViewController: NavigationViewController, didUpdate progress: RouteProgress, with location: CLLocation, rawLocation: CLLocation) {
        if Int(progress.distanceRemaining) % 50 < 10 { print("[example] progress \(Int(progress.distanceRemaining)) m") }
    }

    func navigationViewControllerDidDismiss(_ navigationViewController: NavigationViewController, byCanceling canceled: Bool) {
        status.text = canceled ? "Cancelled" : "Arrived"
        navigationViewController.dismiss(animated: true)
    }
}
