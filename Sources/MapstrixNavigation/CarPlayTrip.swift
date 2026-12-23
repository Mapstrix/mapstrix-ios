#if canImport(CarPlay) && canImport(MapLibre)
import CarPlay
import MapstrixCoreNavigation
import UIKit

/// One trip on the car screen. Follows a service through its notifications, so the service's delegate (the phone) is untouched.
final class CarPlayTrip: NSObject {
    let service: NavigationService
    /// The service stopped, for example because the driver ended the trip on the phone.
    var onEnd: (() -> Void)?
    var onArrivalConfirmed: (() -> Void)?

    private let template: CPMapTemplate
    private let map: CarPlayMapViewController
    private let trip: CPTrip
    private var session: CPNavigationSession?
    private var voice: RouteVoiceController?
    private var shownBanner: VisualInstructionBanner?
    private var arrived = false
    /// CarPlay counts updates; once a second is plenty.
    private var estimatesShown = Date.distantPast

    /// "Then" is worth showing only when the next turn follows soon.
    private static let thenDistance: LocationDistance = 400

    init(service: NavigationService, template: CPMapTemplate, map: CarPlayMapViewController) {
        self.service = service
        self.template = template
        self.map = map
        trip = CPTrip(options: service.routeOptions, choices: [CPRouteChoice(summaryVariants: [service.route.legs.first?.name ?? ""], additionalInformationVariants: [""], selectionSummaryVariants: [""])])
        super.init()
    }

    func begin() {
        session = template.startNavigationSession(for: trip)
        voice = RouteVoiceController(navigationService: service)
        map.navigate(service.route)
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(progressDidChange(_:)), name: .routeControllerProgressDidChange, object: service)
        center.addObserver(self, selector: #selector(willReroute), name: .routeControllerWillReroute, object: service)
        center.addObserver(self, selector: #selector(didReroute), name: .routeControllerDidReroute, object: service)
        center.addObserver(self, selector: #selector(didApproachRoadClosure(_:)), name: .routeControllerDidApproachRoadClosure, object: service)
        center.addObserver(self, selector: #selector(didStop), name: .navigationServiceDidStop, object: service)
        show(service.routeProgress)
        // The car may connect after the phone gave the warning. Alerts sent before its map is up can get lost.
        guard service.routeProgress.upcomingRoadClosure != nil else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, self.session != nil, let closure = self.service.routeProgress.upcomingRoadClosure else { return }
            self.warn(of: closure)
        }
    }

    func close() {
        NotificationCenter.default.removeObserver(self)
        voice?.stopSpeaking()
        voice = nil
        if arrived { session?.finishTrip() } else { session?.cancelTrip() }
        session = nil
        if template.currentNavigationAlert != nil { template.dismissNavigationAlert(animated: true) { _ in } }
    }

    @objc private func progressDidChange(_ n: Notification) {
        guard let progress = n.userInfo?[RouteControllerNotificationUserInfoKey.routeProgressKey] as? RouteProgress else { return }
        if let location = n.userInfo?[RouteControllerNotificationUserInfoKey.locationKey] as? CLLocation { map.update(location: location, progress: progress) }
        show(progress)
        if progress.isFinalLeg, progress.routeIsComplete, !arrived { arrive() }
    }

    @objc private func didApproachRoadClosure(_ n: Notification) {
        guard let closure = n.userInfo?[RouteControllerNotificationUserInfoKey.roadClosureKey] as? UpcomingRoadClosure else { return }
        warn(of: closure)
    }

    private func warn(of closure: UpcomingRoadClosure) {
        guard !arrived else { return }
        let title = closure.distance > 0 ? "Road reported closed in \(DistanceFormatter.string(closure.distance))" : "Road reported closed here"
        let ok = CPAlertAction(title: "OK", style: .default) { _ in }
        present(CPNavigationAlert(titleVariants: [title, "Road closed ahead"], subtitleVariants: nil, image: UIImage(systemName: "exclamationmark.triangle.fill"),
                                  primaryAction: ok, secondaryAction: nil, duration: 10))
    }

    /// CarPlay ignores a new alert while one is showing.
    private func present(_ alert: CPNavigationAlert) {
        guard template.currentNavigationAlert != nil else { return template.present(navigationAlert: alert, animated: true) }
        template.dismissNavigationAlert(animated: false) { [weak self] _ in
            guard let self, self.session != nil else { return }
            self.template.present(navigationAlert: alert, animated: true)
        }
    }

    @objc private func willReroute() { session?.pauseTrip(for: .rerouting, description: "Finding a new route") }

    @objc private func didReroute() {
        map.navigate(service.route)
        shownBanner = nil
        show(service.routeProgress)
    }

    @objc private func didStop() { onEnd?() }

    private func show(_ progress: RouteProgress) {
        guard let session, !arrived else { return }
        let leg = progress.currentLegProgress
        if let banner = leg.currentStepProgress.currentVisualInstruction, banner != shownBanner {
            shownBanner = banner
            var maneuvers = [maneuver(banner)]
            if let next = leg.upcomingStep, next.distance < Self.thenDistance, let then = next.instructionsDisplayedAlongStep?.first,
               then.primaryInstruction.text != banner.primaryInstruction.text { maneuvers.append(maneuver(then)) }
            session.upcomingManeuvers = maneuvers
            estimatesShown = .distantPast
        }
        guard Date().timeIntervalSince(estimatesShown) >= 0.9 else { return }
        estimatesShown = Date()
        if let current = session.upcomingManeuvers.first {
            session.updateEstimates(CPTravelEstimates(distance: leg.currentStepProgress.distanceRemaining, time: leg.currentStepProgress.durationRemaining), for: current)
        }
        template.update(CPTravelEstimates(distance: progress.distanceRemaining, time: progress.durationRemaining), for: trip, with: .default)
    }

    private func maneuver(_ banner: VisualInstructionBanner) -> CPManeuver {
        let m = CPManeuver()
        m.instructionVariants = banner.primaryInstruction.textVariants
        m.symbolImage = ManeuverView.image(for: banner, size: 50)
        return m
    }

    private func arrive() {
        arrived = true
        let name = service.routeOptions.waypoints.last?.name
        let done = CPAlertAction(title: "Done", style: .default) { [weak self] _ in self?.onArrivalConfirmed?() }
        present(CPNavigationAlert(titleVariants: [name.map { "Arrived at \($0)" }, "You have arrived"].compactMap { $0 }, subtitleVariants: nil,
                                  image: nil, primaryAction: done, secondaryAction: nil, duration: 0))
    }
}
#endif
