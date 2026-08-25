import SwiftUI
import SceneKit
import Combine

// These conditional imports keep the same ContentView file usable on Apple
// platforms that expose either UIKit or AppKit. The current project builds as
// a macOS app, so the AppKit/NSViewRepresentable branch is the active one.
#if canImport(UIKit)
import UIKit
#endif
#if canImport(AppKit)
import AppKit
#endif

// MARK: - Selectable Star Systems
// Each case represents a separate navigable scene. The Solar System uses JPL
// Horizons while nearby stellar systems use the confirmed catalog definitions
// maintained by StarfieldSceneFactory.
enum StarSystem: String, CaseIterable, Identifiable {
    case solarSystem = "Solar System"
    case alphaCentauri = "Alpha Centauri"
    case barnardsStar = "Barnard's Star"
    case sirius = "Sirius"
    case epsilonEridani = "Epsilon Eridani"

    var id: String { rawValue }
}

enum SimulationMode: String, CaseIterable, Identifiable {
    // New historical replays must follow MISSION_REPLAY_GUIDE.md so they stay
    // additive to the complete live scene and share one verified data path.
    case regular = "Live Solar System"
    case voyager1 = "Voyager 1 Replay"
    case voyager2 = "Voyager 2 Replay"
    case marsCuriosity = "Mars Curiosity Replay"
    case cassiniHuygens = "Cassini-Huygens Replay"

    var id: String { rawValue }

    var replayStore: MissionReplayEphemerisStore? {
        switch self {
        case .regular: nil
        case .voyager1: MissionReplayStores.voyager1
        case .voyager2: MissionReplayStores.voyager2
        case .marsCuriosity: MissionReplayStores.marsCuriosity
        case .cassiniHuygens: MissionReplayStores.cassiniHuygens
        }
    }

    var spacecraftName: String? {
        replayStore?.spacecraftName
    }

    var missionButtonTitle: String {
        switch self {
        case .regular: "Live Solar System"
        case .voyager1: "Voyager 1"
        case .voyager2: "Voyager 2"
        case .marsCuriosity: "Mars Curiosity"
        case .cassiniHuygens: "Cassini-Huygens"
        }
    }

    static var replayMissionsAlphabetically: [SimulationMode] {
        allCases
            .filter { $0 != .regular }
            .sorted {
                $0.missionButtonTitle.localizedCaseInsensitiveCompare(
                    $1.missionButtonTitle
                ) == .orderedAscending
            }
    }

    var trailColor: (red: CGFloat, green: CGFloat, blue: CGFloat) {
        switch self {
        case .regular: (0.75, 0.75, 0.75)
        case .voyager1: (0.28, 0.72, 1.0)
        case .voyager2: (0.32, 0.95, 0.78)
        case .marsCuriosity: (1.0, 0.46, 0.20)
        case .cassiniHuygens: (0.96, 0.82, 0.30)
        }
    }
}

enum CameraMovementLimits {
    static let speedOfLightKilometersPerSecond: CGFloat = 299_792.458
    static let speedOfLightAUPerSecond: CGFloat =
        speedOfLightKilometersPerSecond / 149_597_870.7
    static let lockStandoffMultiplier: CGFloat = 10

    static func lockStandoff(for objectRadius: CGFloat) -> CGFloat {
        objectRadius * lockStandoffMultiplier
    }

    static func applyingLightSpeedMovement(
        to speedAUPerSecond: CGFloat,
        isEnabled: Bool
    ) -> CGFloat {
        isEnabled
            ? speedOfLightAUPerSecond
            : speedAUPerSecond
    }

    static func travelDistance(
        commandedSpeedAUPerSecond: CGFloat,
        realSeconds: TimeInterval,
        timeAcceleration: CGFloat,
        scalesWithTimeAcceleration: Bool
    ) -> CGFloat {
        let realTimeScale = scalesWithTimeAcceleration
            ? max(timeAcceleration, 1)
            : 1
        return commandedSpeedAUPerSecond * CGFloat(realSeconds) * realTimeScale
    }

    static func displayedSimulationSpeed(
        commandedSpeed: CGFloat,
        timeAcceleration: CGFloat,
        preservesSpeedThroughTimeWarp: Bool
    ) -> CGFloat {
        preservesSpeedThroughTimeWarp
            ? commandedSpeed
            : commandedSpeed / max(timeAcceleration, 1)
    }

    static func simulationSpeed(
        forTravelDistance distance: CGFloat,
        realSeconds: TimeInterval,
        timeAcceleration: CGFloat
    ) -> CGFloat {
        let simulatedSeconds = CGFloat(realSeconds) * max(timeAcceleration, 1)
        guard simulatedSeconds > 0 else { return 0 }
        return distance / simulatedSeconds
    }

    static func advancedSimulationElapsedTime(
        current: TimeInterval,
        monotonicRealDelta: TimeInterval,
        timeAcceleration: CGFloat,
        isPaused: Bool
    ) -> TimeInterval {
        guard !isPaused else { return current }
        return current + max(monotonicRealDelta, 0) * Double(max(timeAcceleration, 1))
    }

    static func translatedLockOffset(
        _ offset: SCNVector3,
        direction: SCNVector3,
        distance: CGFloat
    ) -> SCNVector3 {
        SCNVector3(
            offset.x + direction.x * distance,
            offset.y + direction.y * distance,
            offset.z + direction.z * distance
        )
    }
}

@MainActor
final class EphemerisLoadingModel: ObservableObject {
    enum Phase: Equatable {
        case loading
        case ready
        case failed(String)
    }

    @Published var phase: Phase = .loading
    @Published var completedBodies = 0
    @Published var totalBodies = 1
    @Published var currentBodyName = "Preparing"

    var progressFraction: Double {
        guard totalBodies > 0 else { return 0 }
        return min(max(Double(completedBodies) / Double(totalBodies), 0), 1)
    }

    func prepare() async {
        phase = .loading
        do {
            try await SolarSystemEphemerisStore.shared.prepareForSimulation { [weak self] completed, total, bodyName in
                self?.completedBodies = completed
                self?.totalBodies = max(total, 1)
                self?.currentBodyName = bodyName
            }
            completedBodies = totalBodies
            currentBodyName = "Ready"
            phase = .ready
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }
}

/// Marker-specific render metadata that must survive independently of the
/// rotating body node. Keeping it on a typed SceneKit node avoids global state
/// and lets every marker use the normal scale path unless it opts in.
final class DistanceMarkerNode: SCNNode {
    var authoredScaleCompensation: CGFloat = 1

    override init() {
        super.init()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }
}

struct ContentView: View {
    private static let simulationDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss 'UTC'"
        return formatter
    }()

    // This value is intentionally simple: every click on Reset changes it,
    // which tells the SceneKit bridge to rebuild the scene from its initial
    // camera position, initial skybox position, and fresh planet animations.
    @State private var resetID = 0
    @State private var timeAcceleration: CGFloat = 1
    @State private var isTimePaused = false
    @State private var isTopToolbarOpen = true
    @State private var isLockMenuOpen = true
    @State private var isMissionMenuOpen = true
    @State private var isInfoArchivePresented = false
    @State private var showMoonTrails = false
    @State private var useLightspeedMovement = false
    @State private var lockedObjectName: String?
    @State private var cameraSpeedAUPerSecond: CGFloat = 0
    @State private var simulationElapsedSeconds: TimeInterval = 0
    @State private var simulationStartDate = Date()
    @State private var selectedStarSystem: StarSystem = .solarSystem
    @State private var simulationMode: SimulationMode = .regular
    @State private var isSceneReady = false
    @State private var pendingSimulationMode: SimulationMode?
    @StateObject private var ephemerisLoading = EphemerisLoadingModel()

    var body: some View {
        ZStack {
            if ephemerisLoading.phase == .ready {
                // The SceneKit view owns the entire interactive 3D experience.
                // SwiftUI is only used here as the app shell and lightweight title overlay.
                StarfieldSceneView(
                    resetID: resetID,
                    starSystem: selectedStarSystem,
                    simulationMode: simulationMode,
                    simulationStartDate: simulationStartDate,
                    timeAcceleration: timeAcceleration,
                    isTimePaused: isTimePaused,
                    useLightspeedMovement: useLightspeedMovement,
                    showMoonTrails: showMoonTrails &&
                        selectedStarSystem == .solarSystem &&
                        simulationMode == .regular,
                    lockedObjectName: lockedObjectName,
                    simulationElapsedSeconds: $simulationElapsedSeconds,
                    cameraSpeedAUPerSecond: $cameraSpeedAUPerSecond,
                    sceneReady: {
                        isSceneReady = true
                        pendingSimulationMode = nil
                    }
                )
                    .ignoresSafeArea()
            }

            if ephemerisLoading.phase != .ready || !isSceneReady {
                ephemerisLoadingView
                    .zIndex(100)
            }

            if ephemerisLoading.phase == .ready {
                topToolbar
                    .padding(.horizontal, 12)
                    .padding(.top, 10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .zIndex(30)

                leftEdgePanel
                    .padding(.leading, 10)
                    .padding(.top, isTopToolbarOpen ? 76 : 52)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .zIndex(20)

                rightEdgePanel
                    .padding(.trailing, 10)
                    .padding(.top, isTopToolbarOpen ? 76 : 52)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .zIndex(20)
            }

            if isInfoArchivePresented {
                InfoArchiveView(initialSystem: selectedStarSystem) {
                    isInfoArchivePresented = false
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .zIndex(200)
            }
        }
        .task {
            await ephemerisLoading.prepare()
        }
        .onChange(of: lockedObjectName) {
            if lockedObjectName != nil {
                timeAcceleration = min(timeAcceleration, 100_000)
            }
        }
        .onChange(of: simulationMode) {
            switchSimulationMode()
        }
    }

    @ViewBuilder
    private var topToolbar: some View {
        if isTopToolbarOpen {
            ZStack {
                HStack(spacing: 10) {
                    Text(simulationMode.replayStore != nil
                        ? simulationMode.rawValue
                        : selectedStarSystem.rawValue)
                        .font(.headline)
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    if simulationMode.replayStore == nil {
                        Picker("System", selection: $selectedStarSystem) {
                            ForEach(StarSystem.allCases) { system in
                                Text(system.rawValue).tag(system)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(width: 160)
                        .onChange(of: selectedStarSystem) {
                            isSceneReady = false
                            lockedObjectName = nil
                            cameraSpeedAUPerSecond = 0
                        }
                    } else {
                        Label("Solar System", systemImage: "globe.americas.fill")
                            .font(.subheadline.bold())
                            .foregroundStyle(.white)
                            .frame(width: 160)
                    }

                    Spacer()

                    HStack(spacing: 7) {
                        Button {
                            timeAcceleration = max(1, timeAcceleration / 10)
                        } label: {
                            Label("Slower", systemImage: "minus")
                        }
                        .help("Decrease time warp")

                        Text("\(Int(timeAcceleration))x")
                            .font(.headline.bold().monospacedDigit())
                            .foregroundStyle(.white)
                            .frame(minWidth: 76)

                        Button {
                            timeAcceleration = min(
                                maximumTimeAcceleration,
                                timeAcceleration * 10
                            )
                        } label: {
                            Label("Faster", systemImage: "plus")
                        }
                        .help("Increase time warp")

                        Button {
                            isTimePaused.toggle()
                        } label: {
                            Label(
                                isTimePaused ? "Resume" : "Pause",
                                systemImage: isTimePaused ? "play.fill" : "pause.fill"
                            )
                        }
                        .help(isTimePaused ? "Resume time" : "Pause time")

                        Button {
                            resetSimulation()
                        } label: {
                            Label("Reset", systemImage: "arrow.counterclockwise")
                        }
                        .help("Reset simulation")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .tint(.white)
                    .foregroundStyle(.black)

                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            isTopToolbarOpen = false
                        }
                    } label: {
                        Image(systemName: "chevron.up")
                            .frame(width: 38, height: 32)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.white)
                    .help("Collapse toolbar")
                }

                HStack(spacing: 24) {
                    Label {
                        Text("\(formattedSpeed(cameraSpeedKilometersPerSecond)) km/s")
                    } icon: {
                        Image(systemName: "speedometer")
                    }
                    Text(formattedSimulationTime)
                }
                .font(.title3.bold().monospacedDigit())
                .foregroundStyle(.white)
                .lineLimit(1)
                .offset(x: -86)
                .allowsHitTesting(false)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(Color.black, in: RoundedRectangle(cornerRadius: 11))
            .overlay {
                RoundedRectangle(cornerRadius: 11)
                    .stroke(.white.opacity(0.42), lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.5), radius: 8, y: 3)
            .transition(.move(edge: .top).combined(with: .opacity))
        } else {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    isTopToolbarOpen = true
                }
            } label: {
                Label("Toolbar", systemImage: "chevron.down")
                    .font(.caption.bold())
                    .frame(minWidth: 92, minHeight: 38)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .background(Color.black, in: Capsule())
            .overlay { Capsule().stroke(.white.opacity(0.42), lineWidth: 1) }
            .transition(.move(edge: .top).combined(with: .opacity))
            .help("Open toolbar")
        }
    }

    @ViewBuilder
    private var leftEdgePanel: some View {
        let objectNames = StarfieldSceneFactory.objectNames(
            for: selectedStarSystem,
            simulationMode: simulationMode
        )

        if isLockMenuOpen {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Objects", systemImage: "scope")
                        .font(.headline)
                    Spacer()
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            isLockMenuOpen = false
                        }
                    } label: {
                        Image(systemName: "chevron.left")
                            .frame(width: 38, height: 34)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Collapse objects and modifiers")
                }

                ScrollView {
                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(objectNames, id: \.self) { name in
                            lockSelectionRow(for: name)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: min(CGFloat(objectNames.count) * 27, 330))

                Divider()
                    .overlay(.white.opacity(0.45))
                Text("Modifiers")
                    .font(.caption.bold())
                    .foregroundStyle(.white)
                    .textCase(.uppercase)

                Toggle(isOn: $useLightspeedMovement) {
                    Label("Lightspeed Movement", systemImage: "gauge.with.dots.needle.67percent")
                        .foregroundStyle(.white)
                }
                .toggleStyle(.switch)
                .controlSize(.small)

                if selectedStarSystem == .solarSystem && simulationMode == .regular {
                    Toggle(isOn: $showMoonTrails) {
                        Label(
                            "Moon Trails",
                            systemImage: "point.3.connected.trianglepath.dotted"
                        )
                        .foregroundStyle(.white)
                    }
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }

                Divider()
                    .overlay(.white.opacity(0.45))

                Button {
                    isInfoArchivePresented = true
                } label: {
                    Label("Object Archive", systemImage: "archivebox.fill")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .tint(.white)
                .foregroundStyle(.black)
                .help("Browse star systems, planets, moons, and other major objects")
            }
            .foregroundStyle(.white)
            .padding(12)
            .frame(width: 210)
            .background(Color.black, in: RoundedRectangle(cornerRadius: 11))
            .overlay {
                RoundedRectangle(cornerRadius: 11)
                    .stroke(.white.opacity(0.42), lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.5), radius: 8, y: 3)
            .transition(.move(edge: .leading).combined(with: .opacity))
        } else {
            edgeTab(
                title: "Objects",
                systemImage: "chevron.right",
                help: "Open objects and modifiers"
            ) {
                withAnimation(.easeInOut(duration: 0.2)) {
                    isLockMenuOpen = true
                }
            }
            .transition(.move(edge: .leading).combined(with: .opacity))
        }
    }

    @ViewBuilder
    private var rightEdgePanel: some View {
        if isMissionMenuOpen {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Missions", systemImage: "paperplane.fill")
                        .font(.headline)
                    Spacer()
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            isMissionMenuOpen = false
                        }
                    } label: {
                        Image(systemName: "chevron.right")
                            .frame(width: 38, height: 34)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Collapse missions")
                }

                ForEach(SimulationMode.replayMissionsAlphabetically) { mission in
                    Button {
                        beginModeTransition(
                            to: simulationMode == mission ? .regular : mission
                        )
                    } label: {
                        Label(
                            mission.missionButtonTitle,
                            systemImage: simulationMode == mission
                                ? "stop.circle.fill"
                                : "play.circle.fill"
                        )
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(pendingSimulationMode != nil)
                    .tint(
                        simulationMode == mission
                            ? .blue
                            : .white
                    )
                    .foregroundStyle(simulationMode == mission ? .white : .black)
                }
            }
            .foregroundStyle(.white)
            .padding(12)
            .frame(width: 210)
            .background(Color.black, in: RoundedRectangle(cornerRadius: 11))
            .overlay {
                RoundedRectangle(cornerRadius: 11)
                    .stroke(.white.opacity(0.42), lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.5), radius: 8, y: 3)
            .transition(.move(edge: .trailing).combined(with: .opacity))
        } else {
            edgeTab(
                title: "Missions",
                systemImage: "chevron.left",
                help: "Open missions"
            ) {
                withAnimation(.easeInOut(duration: 0.2)) {
                    isMissionMenuOpen = true
                }
            }
            .transition(.move(edge: .trailing).combined(with: .opacity))
        }
    }

    private func edgeTab(
        title: String,
        systemImage: String,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .frame(width: 46, height: 62)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .background(Color.black, in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(.white.opacity(0.42), lineWidth: 1)
        }
        .accessibilityLabel(title)
        .help(help)
    }

    private func lockSelectionRow(for name: String) -> some View {
        let isSelected = lockedObjectName == name

        return Button {
            lockedObjectName = isSelected ? nil : name
        } label: {
            HStack(spacing: 9) {
                ZStack {
                    Circle()
                        .stroke(.white, lineWidth: 2)
                        .frame(width: 17, height: 17)

                    if isSelected {
                        Circle()
                            .fill(.blue)
                            .frame(width: 13, height: 13)
                        Circle()
                            .fill(.white)
                            .frame(width: 5, height: 5)
                    }
                }

                Text(name)
                    .foregroundStyle(.white)
                    .lineLimit(1)

                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: 20, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Lock onto \(name)")
        .accessibilityValue(isSelected ? "Selected" : "Not selected")
    }

    private func resetSimulation() {
        isSceneReady = false
        resetID += 1
        timeAcceleration = 1
        isTimePaused = false
        lockedObjectName = nil
        cameraSpeedAUPerSecond = 0
        simulationStartDate = simulationMode.replayStore?.missionStartDate ?? Date()
        simulationElapsedSeconds = 0
    }

    private var maximumTimeAcceleration: CGFloat {
        lockedObjectName == nil ? 1_000_000_000 : 100_000
    }

    private var cameraSpeedKilometersPerSecond: CGFloat {
        cameraSpeedAUPerSecond * StarfieldSceneFactory.kilometersPerAstronomicalUnit
    }

    private func beginModeTransition(to mode: SimulationMode) {
        guard mode != simulationMode, pendingSimulationMode == nil else { return }
        pendingSimulationMode = mode
        isSceneReady = false

        // Give SwiftUI one frame to present the loading overlay before the
        // synchronous SceneKit scene construction begins on the main thread.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            simulationMode = mode
        }
    }

    private func switchSimulationMode() {
        selectedStarSystem = .solarSystem
        isSceneReady = false
        resetID += 1
        timeAcceleration = 1
        isTimePaused = false
        lockedObjectName = nil
        cameraSpeedAUPerSecond = 0
        simulationElapsedSeconds = 0
        simulationStartDate = simulationMode.replayStore?.missionStartDate ?? Date()
    }

    private var ephemerisLoadingView: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 18) {
                Text(loadingTitle)
                    .font(.largeTitle.bold())
                    .foregroundStyle(.white)

                switch ephemerisLoading.phase {
                case .loading:
                    ProgressView(value: ephemerisLoading.progressFraction)
                        .progressViewStyle(.linear)
                        .tint(.white)
                        .frame(width: 360)
                    Text("\(ephemerisLoading.completedBodies) / \(ephemerisLoading.totalBodies) ephemerides")
                        .font(.headline.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.9))
                    Text(ephemerisLoading.currentBodyName)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.65))
                case .ready:
                    ProgressView()
                        .controlSize(.large)
                        .tint(.white)
                    Text("Building scene and orbital paths")
                        .font(.headline)
                        .foregroundStyle(.white.opacity(0.9))
                    Text("Preparing the first rendered frame…")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.65))
                case .failed(let message):
                    Text("Unable to load JPL Horizons data")
                        .font(.headline)
                        .foregroundStyle(.white)
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.7))
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 460)
                    Button {
                        Task { await ephemerisLoading.prepare() }
                    } label: {
                        Label("Retry", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding(32)
        }
    }

    private var loadingTitle: String {
        guard let pendingSimulationMode else { return "Loading Solar System" }
        return pendingSimulationMode.replayStore == nil
            ? "Returning to Live Solar System"
            : "Loading \(pendingSimulationMode.rawValue)"
    }

    private var formattedSimulationTime: String {
        let simulatedDate = simulationStartDate.addingTimeInterval(simulationElapsedSeconds)
        return Self.simulationDateFormatter.string(from: simulatedDate)
    }

    private func formattedSpeed(_ speed: CGFloat) -> String {
        String(format: "%.0f", Double(speed))
    }
}

// MARK: - Platform-specific SceneKit bridge
#if canImport(UIKit)
// This iOS bridge is kept so the SceneKit content can still be hosted by a
// UIKit-backed SwiftUI view if the target changes in the future.
struct StarfieldSceneView: UIViewRepresentable {
    // SwiftUI changes this value when the user presses Reset. The SceneKit view
    // compares it with the last handled value to decide whether to rebuild.
    let resetID: Int
    let starSystem: StarSystem
    let simulationMode: SimulationMode
    let simulationStartDate: Date
    let timeAcceleration: CGFloat
    let isTimePaused: Bool
    let useLightspeedMovement: Bool
    let showMoonTrails: Bool
    let lockedObjectName: String?
    @Binding var simulationElapsedSeconds: TimeInterval
    @Binding var cameraSpeedAUPerSecond: CGFloat
    let sceneReady: () -> Void

    func makeUIView(context: Context) -> SCNView {
        // Create the SceneKit view, attach the generated scene, and enable
        // SceneKit's built-in camera controls for UIKit platforms.
        let scnView = InteractiveSCNView_iOS()
        let scene = StarfieldSceneFactory.makeScene(for: starSystem, simulationMode: simulationMode)
        scnView.scene = scene
        scnView.backgroundColor = .black
        scnView.allowsCameraControl = true
        scnView.isPlaying = true
        scnView.antialiasingMode = .multisampling4X

        // The UIKit branch creates a simple point-of-view camera so the same
        // scene can be rendered outside the macOS-specific free-flight camera.
        let cameraNode = StarfieldSceneFactory.makeCameraNode()
        scene.rootNode.addChildNode(cameraNode)
        scnView.pointOfView = cameraNode
        scnView.navigationCamera = cameraNode
        scnView.sceneReadyHandler = sceneReady
        StarfieldSceneFactory.moveSkySphere(in: scene, to: cameraNode.position)

        return scnView
    }

    func updateUIView(_ uiView: SCNView, context: Context) {
        guard let interactiveView = uiView as? InteractiveSCNView_iOS else { return }
        interactiveView.resetSimulationIfNeeded(
            resetID: resetID,
            starSystem: starSystem,
            simulationMode: simulationMode
        )
        interactiveView.applyTimeAcceleration(timeAcceleration)
        interactiveView.setTimePaused(isTimePaused)
        interactiveView.setLightspeedMovementEnabled(useLightspeedMovement)
        interactiveView.setMoonTrailsEnabled(showMoonTrails)
        StarfieldSceneFactory.applySimulationTime(
            simulationElapsedSeconds,
            simulationDate: simulationStartDate.addingTimeInterval(simulationElapsedSeconds),
            simulationMode: simulationMode,
            to: uiView.scene
        )
        interactiveView.updateMoonTrails(
            at: simulationStartDate.addingTimeInterval(simulationElapsedSeconds)
        )
        interactiveView.orientCameraTowardEarthIfNeeded()
    }
}

final class InteractiveSCNView_iOS: SCNView {
    // This camera reference is moved by the iOS key-command handlers below.
    weak var navigationCamera: SCNNode?
    private var currentResetID: Int?
    private var currentStarSystem: StarSystem?
    private var currentSimulationMode: SimulationMode?
    private var shouldOrientCameraTowardEarthOnSpawn = false
    private let moonTrailController = StarfieldSceneFactory.MoonTrailController()
    private var isLightspeedMovementEnabled = false
    private var currentTimeAcceleration: CGFloat = 1
    var sceneReadyHandler: (() -> Void)?

    override var canBecomeFirstResponder: Bool { true }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        becomeFirstResponder()
    }

    override var keyCommands: [UIKeyCommand]? {
        // Hardware keyboard support for iPad-style testing. The macOS branch
        // below has a more complete continuous movement system.
        return [
            UIKeyCommand(input: "w", modifierFlags: [], action: #selector(moveForward)),
            UIKeyCommand(input: "s", modifierFlags: [], action: #selector(moveBackward)),
            UIKeyCommand(input: "a", modifierFlags: [], action: #selector(strafeLeft)),
            UIKeyCommand(input: "d", modifierFlags: [], action: #selector(strafeRight)),
            UIKeyCommand(input: UIKeyCommand.inputUpArrow, modifierFlags: [], action: #selector(moveForward)),
            UIKeyCommand(input: UIKeyCommand.inputDownArrow, modifierFlags: [], action: #selector(moveBackward)),
            UIKeyCommand(input: UIKeyCommand.inputLeftArrow, modifierFlags: [], action: #selector(strafeLeft)),
            UIKeyCommand(input: UIKeyCommand.inputRightArrow, modifierFlags: [], action: #selector(strafeRight)),
        ]
    }

    func resetSimulationIfNeeded(
        resetID: Int,
        starSystem: StarSystem,
        simulationMode: SimulationMode
    ) {
        // SwiftUI may call updateUIView often. This guard makes reset happen
        // only when the button has actually requested a new simulation state.
        guard currentResetID != resetID ||
                currentStarSystem != starSystem ||
                currentSimulationMode != simulationMode
        else { return }
        currentResetID = resetID
        currentStarSystem = starSystem
        currentSimulationMode = simulationMode
        moonTrailController.reset(in: scene)
        lastSynchronizedSimulationStartDate = nil
        shouldOrientCameraTowardEarthOnSpawn = true

        let scene = StarfieldSceneFactory.makeScene(for: starSystem, simulationMode: simulationMode)
        self.scene = scene
        backgroundColor = .black
        allowsCameraControl = true
        isPlaying = true
        antialiasingMode = .multisampling4X

        let cameraNode = StarfieldSceneFactory.makeCameraNode()
        scene.rootNode.addChildNode(cameraNode)
        pointOfView = cameraNode
        navigationCamera = cameraNode
        StarfieldSceneFactory.moveSkySphere(in: scene, to: cameraNode.position)
        DispatchQueue.main.async { [weak self] in self?.sceneReadyHandler?() }
    }

    func orientCameraTowardEarthIfNeeded() {
        guard
            shouldOrientCameraTowardEarthOnSpawn,
            let scene,
            let camera = navigationCamera,
            let currentStarSystem,
            let angles = StarfieldSceneFactory.spawnFacingCameraAngles(
                in: scene,
                starSystem: currentStarSystem,
                from: camera.position
            )
        else { return }
        camera.eulerAngles = angles
        shouldOrientCameraTowardEarthOnSpawn = false
    }

    func applyTimeAcceleration(_ factor: CGFloat) {
        currentTimeAcceleration = min(max(factor, 1), 1_000_000_000)
        StarfieldSceneFactory.applyTimeAcceleration(currentTimeAcceleration, to: scene)
    }

    func setTimePaused(_ isPaused: Bool) {
        scene?.isPaused = isPaused
    }

    func setLightspeedMovementEnabled(_ isEnabled: Bool) {
        isLightspeedMovementEnabled = isEnabled
    }

    func setMoonTrailsEnabled(_ isEnabled: Bool) {
        moonTrailController.setEnabled(isEnabled, in: scene)
    }

    func updateMoonTrails(at date: Date) {
        guard let scene, let camera = navigationCamera else { return }
        moonTrailController.update(
            in: scene,
            at: date
        )
    }

    private func move(by vector: SCNVector3, fast: Bool) {
        guard let cam = navigationCamera else { return }
        let adaptiveSpeed: CGFloat = fast ? 2.5 : 1.0
        let speed = CameraMovementLimits.applyingLightSpeedMovement(
            to: adaptiveSpeed,
            isEnabled: isLightspeedMovementEnabled
        )
        // Convert local camera-space movement into world-space movement using
        // the camera transform, then apply it to the camera position.
        let t = cam.presentation.transform
        let m11 = Float(t.m11)
        let m12 = Float(t.m12)
        let m13 = Float(t.m13)
        let m21 = Float(t.m21)
        let m22 = Float(t.m22)
        let m23 = Float(t.m23)
        let m31 = Float(t.m31)
        let m32 = Float(t.m32)
        let m33 = Float(t.m33)

        let vx = vector.x
        let vy = vector.y
        let vz = vector.z

        let dx = m11 * vx + m21 * vy + m31 * vz
        let dy = m12 * vx + m22 * vy + m32 * vz
        let dz = m13 * vx + m23 * vy + m33 * vz

        let dir = SCNVector3(dx, dy, dz)

        let movementScale = isLightspeedMovementEnabled
            ? max(currentTimeAcceleration, 1)
            : 1
        let newX = cam.position.x + dir.x * speed * movementScale
        let newY = cam.position.y + dir.y * speed * movementScale
        let newZ = cam.position.z + dir.z * speed * movementScale
        cam.position = SCNVector3(newX, newY, newZ)
        StarfieldSceneFactory.moveSkySphere(in: scene, to: cam.position)
    }

    @objc private func moveForward(_ sender: UIKeyCommand) { move(by: SCNVector3(0, 0, -0.5), fast: sender.modifierFlags.contains(.shift)) }
    @objc private func moveBackward(_ sender: UIKeyCommand) { move(by: SCNVector3(0, 0, 0.5), fast: sender.modifierFlags.contains(.shift)) }
    @objc private func strafeLeft(_ sender: UIKeyCommand) { move(by: SCNVector3(-0.5, 0, 0), fast: sender.modifierFlags.contains(.shift)) }
    @objc private func strafeRight(_ sender: UIKeyCommand) { move(by: SCNVector3(0.5, 0, 0), fast: sender.modifierFlags.contains(.shift)) }
}
#elseif canImport(AppKit)
// This macOS bridge hosts SceneKit inside SwiftUI. It is the primary path for
// this project and wires the custom NSView subclass into the generated scene.
struct StarfieldSceneView: NSViewRepresentable {
    // SwiftUI changes this value when the user presses Reset. The SceneKit view
    // compares it with the last handled value to decide whether to rebuild.
    let resetID: Int
    let starSystem: StarSystem
    let simulationMode: SimulationMode
    let simulationStartDate: Date
    let timeAcceleration: CGFloat
    let isTimePaused: Bool
    let useLightspeedMovement: Bool
    let showMoonTrails: Bool
    let lockedObjectName: String?
    @Binding var simulationElapsedSeconds: TimeInterval
    @Binding var cameraSpeedAUPerSecond: CGFloat
    let sceneReady: () -> Void

    func makeNSView(context: Context) -> InteractiveSCNView_macOS {
        // SCNView is the native macOS view that renders and drives SceneKit.
        // We disable SceneKit's built-in orbit controls because this app uses
        // a first-person/free-flight camera controlled by mouse drag and WASD.
        let scnView = InteractiveSCNView_macOS()
        scnView.sceneReadyHandler = sceneReady
        scnView.speedUpdateHandler = { speed in
            if Thread.isMainThread {
                cameraSpeedAUPerSecond = speed
            } else {
                DispatchQueue.main.async {
                    cameraSpeedAUPerSecond = speed
                }
            }
        }
        scnView.simulationTickHandler = { elapsedSeconds in
            simulationElapsedSeconds = elapsedSeconds
        }
        scnView.resetSimulationIfNeeded(
            resetID: resetID,
            starSystem: starSystem,
            simulationMode: simulationMode
        )
        scnView.applyTimeAcceleration(timeAcceleration)
        scnView.setTimePaused(isTimePaused)
        scnView.setLightspeedMovementEnabled(useLightspeedMovement)
        scnView.setMoonTrailsEnabled(showMoonTrails)
        scnView.applySimulationTime(simulationElapsedSeconds, simulationStartDate: simulationStartDate)
        scnView.setLockedObjectName(lockedObjectName)
        return scnView
    }

    func updateNSView(_ nsView: InteractiveSCNView_macOS, context: Context) {
        // SwiftUI calls this whenever resetID changes. The view owns the actual
        // SceneKit rebuild so camera state, key state, and animations reset
        // together in one place.
        nsView.resetSimulationIfNeeded(
            resetID: resetID,
            starSystem: starSystem,
            simulationMode: simulationMode
        )
        nsView.applyTimeAcceleration(timeAcceleration)
        nsView.setTimePaused(isTimePaused)
        nsView.setLightspeedMovementEnabled(useLightspeedMovement)
        nsView.setMoonTrailsEnabled(showMoonTrails)
        nsView.applySimulationTime(simulationElapsedSeconds, simulationStartDate: simulationStartDate)
        nsView.setLockedObjectName(lockedObjectName)
        nsView.sceneReadyHandler = sceneReady
        nsView.speedUpdateHandler = { speed in
            if Thread.isMainThread {
                cameraSpeedAUPerSecond = speed
            } else {
                DispatchQueue.main.async {
                    cameraSpeedAUPerSecond = speed
                }
            }
        }
        nsView.simulationTickHandler = { elapsedSeconds in
            simulationElapsedSeconds = elapsedSeconds
        }
    }
}

final class InteractiveSCNView_macOS: SCNView, SCNSceneRendererDelegate {
    // MARK: Camera State
    // These properties track the active camera, mouse-look rotation, currently
    // pressed movement keys, and a timer that updates movement every frame.
    weak var navigationCamera: SCNNode?
    var speedUpdateHandler: ((CGFloat) -> Void)?
    var simulationTickHandler: ((TimeInterval) -> Void)?
    var sceneReadyHandler: (() -> Void)?
    private var isWaitingForFirstRenderedFrame = false
    private var lastDragLocation: CGPoint?
    private var yaw: CGFloat = 0
    private var pitch: CGFloat = 0
    private var pressedKeys = Set<UInt16>()
    private var keyboardMonitor: Any?
    private var movementTimer: Timer?
    private var lastFrameTime = Date()
    private var currentResetID: Int?
    private var currentStarSystem: StarSystem?
    private var currentSimulationMode: SimulationMode = .regular
    private let lockStateLock = NSLock()
    private var storedForwardLockTargetName: String?
    private var forwardLockTargetName: String? {
        get {
            lockStateLock.lock()
            defer { lockStateLock.unlock() }
            return storedForwardLockTargetName
        }
        set {
            lockStateLock.lock()
            storedForwardLockTargetName = newValue
            lockStateLock.unlock()
        }
    }
    private var storedLockedCameraOffset: SCNVector3?
    private var lockedCameraOffset: SCNVector3? {
        get {
            lockStateLock.lock()
            defer { lockStateLock.unlock() }
            return storedLockedCameraOffset
        }
        set {
            lockStateLock.lock()
            storedLockedCameraOffset = newValue
            lockStateLock.unlock()
        }
    }
    private var currentTimeAcceleration: CGFloat = 1
    private var isSimulationTimePaused = false
    private var isLightspeedMovementEnabled = false
    private var lastCameraSpeedPosition: SCNVector3?
    private var loadedMoonParentNames: Set<String> = ["Earth"]
    private var moonParentsBeingPreloaded = Set<String>()
    private var pendingMoonLoads: [(parentName: String, moonName: String)] = []
    private var currentSimulationElapsedSeconds: TimeInterval = 0
    private var currentSimulationStartDate = Date()
    // SwiftUI mirrors elapsed time for the HUD, but SceneKit is the clock
    // owner. Only a changed epoch (reset) may write time back into the view.
    private var lastSynchronizedSimulationStartDate: Date?
    private var lastClockUptime: TimeInterval?
    private let simulationTickLock = NSLock()
    private var pendingSimulationTick: TimeInterval?
    private var isSimulationTickDeliveryScheduled = false
    private var activeBeltSectorRoots: [String: SCNNode] = [:]
    private var activeBeltDetailLevels: [String: Bool] = [:]
    private var lastBeltStreamingUpdate = Date.distantPast
    private var shouldOrientCameraTowardEarthOnSpawn = false
    private let moonTrailController = StarfieldSceneFactory.MoonTrailController()

    // MARK: Camera Speed Tuning
    // The camera no longer uses one fixed speed. Instead, speed is calculated
    // from distance to the nearest solar-system object:
    //
    //     speed = nearestSurfaceDistance * asymptoticApproachRatePerSecond
    //
    // The default value below is ln(4), which means that if the camera flies
    // straight toward the nearest object for one second, it covers about three
    // quarters of the remaining distance. Raising this value makes the
    // asymptote feel more aggressive; lowering it makes close-up movement even
    // slower and finer.
    private enum CameraSpeedTuning {
        static let asymptoticApproachRatePerSecond: CGFloat = 1.38629436112
        static let scrollNudgeSeconds: TimeInterval = 1.0 / 12.0
    }

    // MARK: Distance Marker Tuning
    // Every major object has a white billboard marker. The marker's world-space
    // scale is multiplied by camera distance, which keeps its apparent on-screen
    // size stable while leaving the planet/Sun geometry at true scale.
    private enum DistanceMarkerTuning {
        static let planetMarkerScalePerDistance: CGFloat = 0.0052
        static let moonMarkerScalePerDistance: CGFloat = 0.0016
        // Applies only to streamed, close-range asteroid markers. This is four
        // times the original radius and one-third larger than the previous
        // pass, keeping them easy to pick out without becoming planet-like.
        static let asteroidMarkerScreenRadiusPerDistance: CGFloat = 0.0028
        static let innerPlanetLabelFadeStartDistance: CGFloat = 50
        static let innerPlanetLabelMaximumDistance: CGFloat = 60
        static let outerPlanetLabelFadeStartDistance: CGFloat = 170
        static let outerPlanetLabelMaximumDistance: CGFloat = 200
        static let alphaCentauriPlanetFadeStartDistance: CGFloat = 4_500
        static let alphaCentauriPlanetFadeEndDistance: CGFloat = 5_000
        static let alphaCentauriStarFadeStartDistance: CGFloat = 10_800
        static let alphaCentauriStarFadeEndDistance: CGFloat = 12_000
        static let alphaCentauriPrimaryFadeStartDistance: CGFloat = 18_000
        static let alphaCentauriPrimaryFadeEndDistance: CGFloat = 20_000
        static let barnardsPlanetFadeStartDistance: CGFloat = 0.9
        static let barnardsPlanetFadeEndDistance: CGFloat = 1
        static let barnardsStarFadeStartDistance: CGFloat = 1.8
        static let barnardsStarFadeEndDistance: CGFloat = 2
        static let innerPlanetNames: Set<String> = ["Mercury", "Venus", "Earth", "Mars"]
        static let outerPlanetNames: Set<String> = ["Jupiter", "Saturn", "Uranus", "Neptune"]
        // Fixed clearance beyond the visible surface. Tag geometry scales for
        // readability, but its attachment point must remain close to the body.
        static let labelSurfaceClearanceFraction: CGFloat = 0.08

    }

    // MARK: Asteroid Belt Streaming Tuning
    // Belt sectors are evaluated less often than camera movement because they
    // span large regions. Loading at most one missing sector per update spreads
    // node construction across time and prevents a new belt from hitching.
    private enum AsteroidStreamingTuning {
        static let updateInterval: TimeInterval = 0.20
        static let neighboringSectorCount = 1
    }

    // MARK: Focus + Lifecycle
    // SceneKit views do not always become first responder when launched from a
    // built app, so the view accepts first mouse and installs a local key monitor.
    override var acceptsFirstResponder: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    deinit {
        if let keyboardMonitor {
            NSEvent.removeMonitor(keyboardMonitor)
        }
        movementTimer?.invalidate()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.makeFirstResponder(self)
        installKeyboardMonitorIfNeeded()
        startMovementTimer()
    }

    // MARK: Reset
    // Rebuilding the SceneKit scene is the cleanest reset because it restores
    // the camera position, clears held-key state, recenters the moving skybox,
    // and restarts every planet/orbit SCNAction from the beginning.
    func resetSimulationIfNeeded(
        resetID: Int,
        starSystem: StarSystem,
        simulationMode: SimulationMode
    ) {
        guard currentResetID != resetID ||
                currentStarSystem != starSystem ||
                currentSimulationMode != simulationMode
        else { return }
        currentResetID = resetID
        currentStarSystem = starSystem
        currentSimulationMode = simulationMode
        moonTrailController.reset(in: scene)

        pressedKeys.removeAll()
        forwardLockTargetName = nil
        lockedCameraOffset = nil
        lastCameraSpeedPosition = nil
        loadedMoonParentNames = ["Earth"]
        moonParentsBeingPreloaded.removeAll()
        pendingMoonLoads.removeAll()
        activeBeltSectorRoots.removeAll()
        activeBeltDetailLevels.removeAll()
        lastBeltStreamingUpdate = .distantPast
        lastDragLocation = nil
        yaw = 0
        pitch = 0
        lastFrameTime = Date()
        lastClockUptime = nil
        lastSynchronizedSimulationStartDate = nil
        shouldOrientCameraTowardEarthOnSpawn = true

        let scene = StarfieldSceneFactory.makeScene(for: starSystem, simulationMode: simulationMode)
        self.scene = scene
        backgroundColor = .black
        allowsCameraControl = false
        isPlaying = true
        antialiasingMode = .multisampling4X
        delegate = self
        isWaitingForFirstRenderedFrame = true

        let cameraNode = StarfieldSceneFactory.makeCameraNode()
        scene.rootNode.addChildNode(cameraNode)
        pointOfView = cameraNode
        navigationCamera = cameraNode
        StarfieldSceneFactory.moveSkySphere(in: scene, to: cameraNode.position)
        if simulationMode == .regular {
            SolarSystemEphemerisStore.shared.refreshIfNeeded()
        }
        applyTimeAcceleration(currentTimeAcceleration)
    }

    func renderer(_ renderer: any SCNSceneRenderer, didRenderScene scene: SCNScene, atTime time: TimeInterval) {
        guard isWaitingForFirstRenderedFrame else { return }
        isWaitingForFirstRenderedFrame = false
        DispatchQueue.main.async { [weak self] in
            self?.sceneReadyHandler?()
        }
    }

    func renderer(_ renderer: any SCNSceneRenderer, updateAtTime time: TimeInterval) {
        let clockUptime = ProcessInfo.processInfo.systemUptime
        guard let previousClockUptime = lastClockUptime else {
            lastClockUptime = clockUptime
            return
        }

        // Drive simulation time from the monotonic system clock, not from the
        // renderer's presentation timestamp. Camera work, event tracking, or
        // an expensive frame can delay rendering, but can no longer discard
        // the real time that elapsed during that delay.
        let rawDeltaTime = max(clockUptime - previousClockUptime, 0)
        lastClockUptime = clockUptime
        currentSimulationElapsedSeconds = CameraMovementLimits.advancedSimulationElapsedTime(
            current: currentSimulationElapsedSeconds,
            monotonicRealDelta: rawDeltaTime,
            timeAcceleration: currentTimeAcceleration,
            isPaused: isSimulationTimePaused
        )
        if let replayStore = currentSimulationMode.replayStore {
            let maximumElapsed = replayStore.missionStopDate
                .timeIntervalSince(currentSimulationStartDate)
            currentSimulationElapsedSeconds = min(
                max(currentSimulationElapsedSeconds, 0),
                maximumElapsed
            )
        }
        StarfieldSceneFactory.applySimulationTime(
            currentSimulationElapsedSeconds,
            simulationDate: currentSimulationDate,
            simulationMode: currentSimulationMode,
            to: scene
        )
        // Orbit and floating-origin transforms are authored without implicit
        // animation. Flush them before reading the presentation tree so the
        // camera, labels, and bodies all use one transform generation. Without
        // this, SceneKit can expose the previous presentation transform for a
        // frame near a system centre, producing visible back-and-forth motion.
        SCNTransaction.flush()
        if let camera = navigationCamera {
            // Anything whose visual result depends on a moving body must use
            // the same frame timestamp as that body. Running these on the
            // independent movement timer made locks and labels chase alternate
            // old/new positions at extreme time acceleration.
            updateLockedCameraPosition()
            rebaseSceneAroundCameraIfNeeded()
            updateLockedCameraAim()
            updateDistanceMarkers(cameraPosition: camera.position)
            updateSatelliteOrbitVisibility(
                cameraPosition: camera.presentation.worldPosition
            )
            moonTrailController.update(
                in: scene,
                at: currentSimulationDate
            )
        }
        publishSimulationTick(currentSimulationElapsedSeconds)
    }

    func applyTimeAcceleration(_ factor: CGFloat) {
        currentTimeAcceleration = min(max(factor, 1), 1_000_000_000)
        StarfieldSceneFactory.applyTimeAcceleration(currentTimeAcceleration, to: scene)
    }

    func setTimePaused(_ isPaused: Bool) {
        isSimulationTimePaused = isPaused
    }

    func setLightspeedMovementEnabled(_ isEnabled: Bool) {
        isLightspeedMovementEnabled = isEnabled
    }

    func setMoonTrailsEnabled(_ isEnabled: Bool) {
        moonTrailController.setEnabled(isEnabled, in: scene)
    }

    func applySimulationTime(_ elapsedSeconds: TimeInterval, simulationStartDate: Date) {
        guard lastSynchronizedSimulationStartDate != simulationStartDate else { return }
        lastSynchronizedSimulationStartDate = simulationStartDate
        currentSimulationElapsedSeconds = elapsedSeconds
        currentSimulationStartDate = simulationStartDate
        lastClockUptime = ProcessInfo.processInfo.systemUptime
        StarfieldSceneFactory.applySimulationTime(
            elapsedSeconds,
            simulationDate: currentSimulationDate,
            simulationMode: currentSimulationMode,
            to: scene
        )
        orientCameraTowardEarthIfNeeded()
    }

    private var currentSimulationDate: Date {
        currentSimulationStartDate.addingTimeInterval(currentSimulationElapsedSeconds)
    }

    private func publishSimulationTick(_ elapsedSeconds: TimeInterval) {
        simulationTickLock.lock()
        pendingSimulationTick = elapsedSeconds
        guard !isSimulationTickDeliveryScheduled else {
            simulationTickLock.unlock()
            return
        }
        isSimulationTickDeliveryScheduled = true
        simulationTickLock.unlock()

        // Deliver only the newest elapsed value if rendering produces updates
        // faster than SwiftUI can consume them. This prevents movement/speed
        // updates from building a queue of stale clock values on the main run
        // loop while preserving the full-rate renderer clock internally.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.simulationTickLock.lock()
            let latest = self.pendingSimulationTick
            self.pendingSimulationTick = nil
            self.isSimulationTickDeliveryScheduled = false
            self.simulationTickLock.unlock()
            if let latest {
                self.simulationTickHandler?(latest)
            }
        }
    }

    private func orientCameraTowardEarthIfNeeded() {
        guard
            shouldOrientCameraTowardEarthOnSpawn,
            let scene,
            let camera = navigationCamera,
            let currentStarSystem,
            let angles = StarfieldSceneFactory.spawnFacingCameraAngles(
                in: scene,
                starSystem: currentStarSystem,
                from: camera.position
            )
        else { return }

        pitch = angles.x
        yaw = angles.y
        camera.eulerAngles = angles
        shouldOrientCameraTowardEarthOnSpawn = false
    }

    func setLockedObjectName(_ objectName: String?) {
        guard forwardLockTargetName != objectName else { return }

        // Lock state can be requested by SwiftUI while SceneKit is rendering.
        // Clear the synchronized target first so the renderer's single marker-
        // color pass observes either the new lock or no lock, never a stale
        // transition that another thread tries to repair by mutating materials.
        forwardLockTargetName = nil
        lockedCameraOffset = nil
        navigationCamera?.camera?.zNear = StarfieldSceneFactory.defaultCameraNearPlane

        guard let objectName else { return }

        lockCamera(to: objectName)
    }

    // MARK: Mouse Look
    // Click-dragging rotates the camera directly. This makes the skybox feel
    // like a navigable space instead of SceneKit orbiting around a hidden point.
    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let location = convert(event.locationInWindow, from: nil)
        lastDragLocation = location
    }

    override func mouseDragged(with event: NSEvent) {
        let location = convert(event.locationInWindow, from: nil)
        defer { lastDragLocation = location }

        guard let lastDragLocation, let cam = navigationCamera else { return }
        let delta = CGPoint(
            x: location.x - lastDragLocation.x,
            y: location.y - lastDragLocation.y
        )
        let sensitivity: CGFloat = 0.006

        if forwardLockTargetName != nil,
           let offset = lockedCameraOffset {
            // A locked camera must continue looking at its target, so changing
            // only its Euler angles is immediately undone by the render loop.
            // Orbit the saved target-relative offset instead. This preserves
            // the lock and standoff while making mouse dragging useful.
            let radius = sqrt(
                offset.x * offset.x +
                    offset.y * offset.y +
                    offset.z * offset.z
            )
            guard radius > 0 else { return }

            var azimuth = atan2(offset.x, offset.z)
            var elevation = asin(min(max(offset.y / radius, -1), 1))
            azimuth -= delta.x * sensitivity
            elevation += delta.y * sensitivity
            elevation = min(
                max(elevation, -.pi / 2 + 0.02),
                .pi / 2 - 0.02
            )

            let horizontalRadius = cos(elevation) * radius
            lockedCameraOffset = SCNVector3(
                sin(azimuth) * horizontalRadius,
                sin(elevation) * radius,
                cos(azimuth) * horizontalRadius
            )
            return
        }

        yaw -= delta.x * sensitivity
        pitch += delta.y * sensitivity
        pitch = min(max(pitch, -.pi / 2 + 0.02), .pi / 2 - 0.02)
        cam.eulerAngles = SCNVector3(pitch, yaw, 0)
    }

    override func mouseUp(with event: NSEvent) {
        lastDragLocation = nil
    }

    // MARK: Scroll Movement
    // Scrolling gives a small forward/backward nudge. WASD remains the main
    // movement method, but this is useful for quick adjustments while looking.
    override func scrollWheel(with event: NSEvent) {
        guard let cam = navigationCamera else { return }

        if let targetName = forwardLockTargetName,
           let offset = lockedCameraOffset,
           let object = scene.flatMap({ scene in
               StarfieldSceneFactory.navigationObjects(in: scene).first {
                   $0.nodeName == targetName
               }
           }) {
            // Locked zoom changes the target-relative standoff directly. The
            // previous nearest-surface speed becomes extremely small for a
            // metre-scale spacecraft, making scroll movement imperceptible.
            let currentDistance = max(
                sqrt(offset.x * offset.x + offset.y * offset.y + offset.z * offset.z),
                object.radius * 2.2
            )
            let zoomFactor: CGFloat = event.scrollingDeltaY > 0 ? 0.84 : 1.19
            let minimumDistance = object.radius * 2.2
            let requestedDistance = min(
                max(currentDistance * zoomFactor, minimumDistance),
                500
            )
            let requestedSpeed = abs(requestedDistance - currentDistance) /
                CGFloat(CameraSpeedTuning.scrollNudgeSeconds)
            let movementSpeed = CameraMovementLimits.applyingLightSpeedMovement(
                to: requestedSpeed,
                isEnabled: isLightspeedMovementEnabled
            )
            let simulatedTimeScale = isSimulationTimePaused ? 1 : currentTimeAcceleration
            let movementDistance = CameraMovementLimits.travelDistance(
                commandedSpeedAUPerSecond: movementSpeed,
                realSeconds: CameraSpeedTuning.scrollNudgeSeconds,
                timeAcceleration: simulatedTimeScale,
                scalesWithTimeAcceleration: isLightspeedMovementEnabled
            )
            let signedRequestedDistance = requestedDistance - currentDistance
            let actualMovementDistance = min(
                abs(signedRequestedDistance),
                movementDistance
            )
            let nextDistance = min(
                max(
                    currentDistance +
                        (signedRequestedDistance < 0 ? -actualMovementDistance : actualMovementDistance),
                    minimumDistance
                ),
                500
            )
            let offsetDirection = normalized(offset)
            let safeDirection = isZero(offsetDirection)
                ? SCNVector3(0, 0, 1)
                : offsetDirection

            lockedCameraOffset = SCNVector3(
                safeDirection.x * nextDistance,
                safeDirection.y * nextDistance,
                safeDirection.z * nextDistance
            )
            publishCameraSpeed(
                CameraMovementLimits.simulationSpeed(
                    forTravelDistance: abs(nextDistance - currentDistance),
                    realSeconds: CameraSpeedTuning.scrollNudgeSeconds,
                    timeAcceleration: simulatedTimeScale
                )
            )
            return
        }

        let direction: CGFloat = event.scrollingDeltaY > 0 ? -1 : 1
        let movementVector = SCNVector3(0, 0, direction)
        let worldDirection = worldDirection(for: movementVector)
        let speed = cameraSpeed(
            near: cam.presentation.position,
            shifted: event.modifierFlags.contains(.shift)
        )
        let simulatedTimeScale = isSimulationTimePaused ? 1 : currentTimeAcceleration
        publishCameraSpeed(CameraMovementLimits.displayedSimulationSpeed(
            commandedSpeed: speed,
            timeAcceleration: simulatedTimeScale,
            preservesSpeedThroughTimeWarp: isLightspeedMovementEnabled
        ))
        move(
            inWorldDirection: worldDirection,
            distance: CameraMovementLimits.travelDistance(
                commandedSpeedAUPerSecond: speed,
                realSeconds: CameraSpeedTuning.scrollNudgeSeconds,
                timeAcceleration: simulatedTimeScale,
                scalesWithTimeAcceleration: isLightspeedMovementEnabled
            )
        )
        refreshLockedCameraOffset()
        updateLockedCameraAim()
    }

    // MARK: Keyboard Capture
    // The local event monitor makes WASD movement work even when the launched
    // macOS app gives focus to the window rather than directly to the SCNView.
    override func keyDown(with event: NSEvent) {
        guard handleKey(event, isDown: true) else { return super.keyDown(with: event) }
    }

    override func keyUp(with event: NSEvent) {
        guard handleKey(event, isDown: false) else { return super.keyUp(with: event) }
    }

    private func installKeyboardMonitorIfNeeded() {
        guard keyboardMonitor == nil else { return }
        keyboardMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            guard let self else { return event }
            let handled: Bool
            if event.type == .keyDown {
                handled = self.handleKey(event, isDown: true)
            } else {
                handled = self.handleKey(event, isDown: false)
            }
            return handled ? nil : event
        }
    }

    // MARK: Continuous Movement
    // Holding a key changes the camera every frame using real elapsed time.
    // This avoids relying on key-repeat events and keeps speed consistent.
    private func startMovementTimer() {
        guard movementTimer == nil else { return }
        lastFrameTime = Date()
        let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in
            self?.updateMovement()
        }
        movementTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func handleKey(_ event: NSEvent, isDown: Bool) -> Bool {
        guard Self.movementKeyCodes.contains(event.keyCode) else { return false }
        if isDown {
            pressedKeys.insert(event.keyCode)
        } else {
            pressedKeys.remove(event.keyCode)
        }
        return true
    }

    private func updateMovement() {
        let now = Date()
        let deltaTime = now.timeIntervalSince(lastFrameTime)
        lastFrameTime = now
        let previousCameraPosition = lastCameraSpeedPosition

        // A SwiftUI scene/menu transition can consume the matching key-up
        // event after this view saw key-down. Reconcile against the hardware
        // state every movement tick so a released key can never remain latched.
        pressedKeys = pressedKeys.filter {
            CGEventSource.keyState(
                .combinedSessionState,
                key: CGKeyCode($0)
            )
        }

        if let cam = navigationCamera {
            updateLoadedSatelliteSystems(cameraPosition: cam.position)
            processNextPendingMoonLoad()
            updateAsteroidBeltStreamingIfNeeded(cameraPosition: cam.position, at: now)
        }

        guard !pressedKeys.isEmpty else {
            publishActualCameraSpeed(from: previousCameraPosition, over: deltaTime)
            return
        }

        var direction = SCNVector3Zero
        if pressedKeys.contains(Self.keyW) { direction.z -= 1 }
        if pressedKeys.contains(Self.keyS) { direction.z += 1 }
        if pressedKeys.contains(Self.keyA) { direction.x -= 1 }
        if pressedKeys.contains(Self.keyD) { direction.x += 1 }
        if pressedKeys.contains(Self.keyQ) { direction.y -= 1 }
        if pressedKeys.contains(Self.keyE) { direction.y += 1 }

        let length = sqrt(direction.x * direction.x + direction.y * direction.y + direction.z * direction.z)
        guard length > 0 else { return }

        direction = SCNVector3(direction.x / length, direction.y / length, direction.z / length)
        guard let cam = navigationCamera else { return }
        let cameraPosition = cam.position
        let shifted = NSEvent.modifierFlags.contains(.shift)

        let worldDirection = worldDirection(for: direction)
        let speed = cameraSpeed(
            near: cameraPosition,
            shifted: shifted
        )
        // Report commanded travel speed rather than deriving it from absolute
        // camera coordinates. Floating-origin rebases intentionally reset the
        // camera to zero and otherwise make position-difference speed collapse
        // or spike far from the Sun.
        let simulatedTimeScale = isSimulationTimePaused ? 1 : currentTimeAcceleration
        publishCameraSpeed(CameraMovementLimits.displayedSimulationSpeed(
            commandedSpeed: speed,
            timeAcceleration: simulatedTimeScale,
            preservesSpeedThroughTimeWarp: isLightspeedMovementEnabled
        ))
        let movementDistance = CameraMovementLimits.travelDistance(
            commandedSpeedAUPerSecond: speed,
            realSeconds: deltaTime,
            timeAcceleration: simulatedTimeScale,
            scalesWithTimeAcceleration: isLightspeedMovementEnabled
        )
        if forwardLockTargetName != nil {
            moveLockedCamera(
                inWorldDirection: worldDirection,
                distance: movementDistance
            )
        } else {
            move(inWorldDirection: worldDirection, distance: movementDistance)
        }
        updateLockedCameraAim()
        lastCameraSpeedPosition = cam.position
    }

    private var isOnlyMovingForward: Bool {
        pressedKeys.contains(Self.keyW) &&
            !pressedKeys.contains(Self.keyA) &&
            !pressedKeys.contains(Self.keyS) &&
            !pressedKeys.contains(Self.keyD) &&
            !pressedKeys.contains(Self.keyQ) &&
            !pressedKeys.contains(Self.keyE)
    }

    private func cameraSpeed(near cameraPosition: SCNVector3, shifted: Bool) -> CGFloat {
        // This is the central adaptive-speed formula. Far from the model, the
        // nearestSurfaceDistance value is large, so travel is fast. Near a
        // planet or the Sun, the value shrinks toward zero, so movement slows
        // asymptotically and becomes easier to control. The optional lightspeed
        // movement mode replaces that adaptive result with physical light speed.
        // Regular navigation treats this as AU per real second, so time warp
        // lowers only its displayed AU per simulated second. Lightspeed mode is
        // the exception: it preserves c per simulated second by scaling actual
        // translation with the number of simulated seconds elapsed.
        return speedForSurfaceDistance(distanceToNearestSolarSystemSurface(from: cameraPosition))
    }

    private func speedForSurfaceDistance(_ surfaceDistance: CGFloat) -> CGFloat {
        let adaptiveSpeed = max(0, surfaceDistance) *
            CameraSpeedTuning.asymptoticApproachRatePerSecond
        return CameraMovementLimits.applyingLightSpeedMovement(
            to: adaptiveSpeed,
            isEnabled: isLightspeedMovementEnabled
        )
    }

    private func publishCameraSpeed(_ speed: CGFloat) {
        speedUpdateHandler?(speed)
    }

    private func publishActualCameraSpeed(from previousCameraPosition: SCNVector3?, over deltaTime: TimeInterval) {
        guard let cam = navigationCamera else { return }
        let currentCameraPosition = cam.presentation.position
        defer { lastCameraSpeedPosition = currentCameraPosition }

        if pressedKeys.isEmpty, let targetName = forwardLockTargetName {
            let replaySpeed = targetName == currentSimulationMode.spacecraftName
                ? currentSimulationMode.replayStore?.sceneSpeedAUPerSecond(
                    for: targetName,
                    date: currentSimulationDate
                )
                : nil
            let cataloguedSpeed = scene.flatMap {
                StarfieldSceneFactory.cataloguedSceneSpeedAUPerSecond(
                    for: targetName,
                    date: currentSimulationDate,
                    in: $0
                )
            }
            if let targetSpeed = replaySpeed ?? cataloguedSpeed ?? SolarSystemEphemerisStore.shared.sceneSpeedAUPerSecond(
                for: targetName,
                date: currentSimulationDate
            ) {
                publishCameraSpeed(targetSpeed)
                return
            }
        }

        guard let previousCameraPosition, deltaTime > 0 else {
            publishCameraSpeed(0)
            return
        }

        publishCameraSpeed(CameraMovementLimits.simulationSpeed(
            forTravelDistance: distanceBetween(previousCameraPosition, currentCameraPosition),
            realSeconds: deltaTime,
            timeAcceleration: isSimulationTimePaused ? 1 : currentTimeAcceleration
        ))
    }

    private func distanceToNearestSolarSystemSurface(from cameraPosition: SCNVector3) -> CGFloat {
        // Speed is based only on the nearest object's current rendered surface
        // distance. It does not depend on movement direction or lock state.
        guard let scene else { return StarfieldSceneFactory.skyboxRadius }

        var nearestDistance = CGFloat.greatestFiniteMagnitude
        for object in StarfieldSceneFactory.navigationObjects(in: scene) {
            guard let node = scene.rootNode.childNode(withName: object.nodeName, recursively: true) else { continue }
            let objectPosition = node.worldPosition
            let centerDistance = distanceBetween(cameraPosition, objectPosition)
            let surfaceDistance = centerDistance - object.radius
            nearestDistance = min(nearestDistance, surfaceDistance)
        }

        // Streamed asteroids are temporary, unnamed objects, but while their
        // detailed sectors are active they affect movement precision exactly
        // like planets and moons. Direct sector references avoid scene searches.
        for sectorRoot in activeBeltSectorRoots.values {
            for reference in StarfieldSceneFactory.detailedAsteroidReferences(in: sectorRoot) {
                let centerDistance = distanceBetween(
                    cameraPosition,
                    reference.body.worldPosition
                )
                nearestDistance = min(
                    nearestDistance,
                    centerDistance - reference.radius
                )
            }
        }

        return nearestDistance == CGFloat.greatestFiniteMagnitude
            ? StarfieldSceneFactory.skyboxRadius
            : nearestDistance
    }

    private func distanceBetween(_ first: SCNVector3, _ second: SCNVector3) -> CGFloat {
        // Small vector helper used by adaptive movement. Keeping it here makes
        // the speed section self-contained and easy to modify.
        let x = first.x - second.x
        let y = first.y - second.y
        let z = first.z - second.z
        return sqrt(x * x + y * y + z * z)
    }

    private func updateDistanceMarkers(cameraPosition: SCNVector3) {
        // Markers for planets, the Sun, Earth's Moon, and any lazily loaded
        // moon systems are visible. Because non-Earth moons are not loaded
        // until their orbit rings are useful, their names appear at the same
        // time as those rings instead of requiring an extremely close approach
        // to each tiny moon body.
        guard let scene, let camera = navigationCamera else { return }
        let cameraTransform = camera.presentation.worldTransform
        let renderedCameraPosition = camera.presentation.worldPosition
        let screenUp = normalized(SCNVector3(
            cameraTransform.m21,
            cameraTransform.m22,
            cameraTransform.m23
        ))
        let heliocentricCameraDistance: CGFloat? = scene.rootNode
            .childNode(withName: "Centered Solar System Model", recursively: true)
            .map { solarSystem in
                let position = solarSystem.presentation.convertPosition(
                    renderedCameraPosition,
                    from: nil
                )
                return sqrt(
                    position.x * position.x +
                        position.y * position.y +
                        position.z * position.z
                )
            }
        let cataloguedCameraDistance: CGFloat? = currentStarSystem.flatMap { starSystem in
            guard starSystem != .solarSystem,
                  let system = StarfieldSceneFactory.cataloguedSystem(for: starSystem),
                  let root = scene.rootNode.childNode(
                      withName: system.rootName,
                      recursively: true
                  ) else { return nil }
            let localCamera = root.presentation.convertPosition(
                renderedCameraPosition,
                from: nil
            )
            let origin = StarfieldSceneFactory.cataloguedRenderOrigin(
                for: starSystem,
                in: scene
            )
            return CGFloat(simd_length(origin + SIMD3(
                Double(localCamera.x),
                Double(localCamera.y),
                Double(localCamera.z)
            )))
        }

        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0
        SCNTransaction.disableActions = true

        for object in StarfieldSceneFactory.navigationObjects(in: scene) {
            guard
                let bodyNode = scene.rootNode.childNode(withName: object.nodeName, recursively: true),
                let markerNode = scene.rootNode.childNode(withName: object.markerNodeName, recursively: true)
            else { continue }

            // The label, camera, and marker parent all use the same rendered
            // presentation tree. This keeps fast bodies centered while also
            // avoiding the old presentation-to-model conversion mismatch that
            // flickered at large distances and through nested moon parents.
            let bodyPosition = bodyNode.presentation.worldPosition
            let trueCameraDistance = max(
                distanceBetween(renderedCameraPosition, bodyPosition),
                1e-12
            )
            let distance = max(trueCameraDistance, 0.001)
            let surfaceDistance = max(distance - object.radius, 0)
            if let visibilityDistance = object.markerVisibilitySurfaceDistance {
                markerNode.opacity = surfaceDistance <= visibilityDistance ? 1 : 0
            } else {
                markerNode.opacity = 1
            }
            if object.isMoon,
               let moon = StarfieldSceneFactory.satelliteMoons.first(where: {
                   $0.name == object.nodeName
               }),
               let fadeProgress = satelliteAppearanceProgress(
                   for: moon,
                   cameraPosition: renderedCameraPosition
               ) {
                // updateDistanceMarkers is the sole writer of marker opacity
                // during this frame. Previously it reset moon labels to fully
                // visible immediately before the orbit fade tried to hide
                // them, continually restarting SceneKit's implicit opacity
                // transition and leaving names visible after their rings.
                markerNode.opacity = min(markerNode.opacity, fadeProgress)
            }
            if !object.isMoon, let heliocentricCameraDistance {
                let fadeRange: (start: CGFloat, end: CGFloat)?
                if DistanceMarkerTuning.innerPlanetNames.contains(object.nodeName) {
                    fadeRange = (
                        DistanceMarkerTuning.innerPlanetLabelFadeStartDistance,
                        DistanceMarkerTuning.innerPlanetLabelMaximumDistance
                    )
                } else if object.nodeName == "Sun" ||
                            DistanceMarkerTuning.outerPlanetNames.contains(object.nodeName) {
                    fadeRange = (
                        DistanceMarkerTuning.outerPlanetLabelFadeStartDistance,
                        DistanceMarkerTuning.outerPlanetLabelMaximumDistance
                    )
                } else {
                    fadeRange = nil
                }

                if let fadeRange {
                    let visibility = min(max(
                        (fadeRange.end - heliocentricCameraDistance) /
                            (fadeRange.end - fadeRange.start),
                        0
                    ), 1)
                    markerNode.opacity = min(markerNode.opacity, visibility)
                }
            } else if !object.isMoon,
                      let currentStarSystem,
                      let system = StarfieldSceneFactory.cataloguedSystem(for: currentStarSystem) {
                let planet = system.planets.first { $0.name == object.nodeName }
                let fadeRange: (start: CGFloat, end: CGFloat)
                let fadeDistance: CGFloat
                if let planet {
                    if currentStarSystem == .alphaCentauri {
                        fadeRange = (
                            DistanceMarkerTuning.alphaCentauriPlanetFadeStartDistance,
                            DistanceMarkerTuning.alphaCentauriPlanetFadeEndDistance
                        )
                    } else if currentStarSystem == .barnardsStar {
                        fadeRange = (
                            DistanceMarkerTuning.barnardsPlanetFadeStartDistance,
                            DistanceMarkerTuning.barnardsPlanetFadeEndDistance
                        )
                    } else if planet.orbit.semiMajorAxis < 2 {
                        fadeRange = (
                            DistanceMarkerTuning.innerPlanetLabelFadeStartDistance,
                            DistanceMarkerTuning.innerPlanetLabelMaximumDistance
                        )
                    } else {
                        fadeRange = (
                            DistanceMarkerTuning.outerPlanetLabelFadeStartDistance,
                            DistanceMarkerTuning.outerPlanetLabelMaximumDistance
                        )
                    }

                    // Planet-label ranges are local to their host star. Using
                    // the system barycentre here made Proxima's planets appear
                    // permanently out of range because Proxima itself is
                    // thousands of AU from Alpha Centauri A/B.
                    if let host = scene.rootNode.childNode(
                        withName: planet.hostStarName,
                        recursively: true
                    ) {
                        fadeDistance = distanceBetween(
                            renderedCameraPosition,
                            host.presentation.worldPosition
                        )
                    } else {
                        fadeDistance = distance
                    }
                } else if currentStarSystem == .alphaCentauri {
                    let isWidePrimary = object.nodeName == "Alpha Centauri A" ||
                        object.nodeName == "Proxima Centauri"
                    fadeRange = isWidePrimary
                        ? (
                            DistanceMarkerTuning.alphaCentauriPrimaryFadeStartDistance,
                            DistanceMarkerTuning.alphaCentauriPrimaryFadeEndDistance
                        )
                        : (
                            DistanceMarkerTuning.alphaCentauriStarFadeStartDistance,
                            DistanceMarkerTuning.alphaCentauriStarFadeEndDistance
                        )
                    fadeDistance = cataloguedCameraDistance ?? distance
                } else if currentStarSystem == .barnardsStar {
                    fadeRange = (
                        DistanceMarkerTuning.barnardsStarFadeStartDistance,
                        DistanceMarkerTuning.barnardsStarFadeEndDistance
                    )
                    fadeDistance = cataloguedCameraDistance ?? distance
                } else {
                    fadeRange = (
                        DistanceMarkerTuning.outerPlanetLabelFadeStartDistance,
                        DistanceMarkerTuning.outerPlanetLabelMaximumDistance
                    )
                    fadeDistance = cataloguedCameraDistance ?? distance
                }
                let visibility = min(max(
                    (fadeRange.end - fadeDistance) / (fadeRange.end - fadeRange.start),
                    0
                ), 1)
                markerNode.opacity = min(markerNode.opacity, visibility)
            }
            // The text geometry is authored as a fraction of the body's real
            // radius. Dividing by that radius here cancels the body's scale,
            // while multiplying by camera distance keeps the apparent screen
            // size constant. Moons use a smaller screen factor than planets.
            let markerScalePerDistance = object.isMoon
                ? DistanceMarkerTuning.moonMarkerScalePerDistance
                : DistanceMarkerTuning.planetMarkerScalePerDistance
            let authoredScaleCompensation =
                (markerNode as? DistanceMarkerNode)?.authoredScaleCompensation ?? 1
            let markerScale = distance * markerScalePerDistance /
                max(object.radius, 0.0000000001) * authoredScaleCompensation
            markerNode.scale = SCNVector3(markerScale, markerScale, markerScale)

            // Position the label in camera-up space rather than body-local Y.
            // A body can be axially tilted or rotating, so a fixed child-node
            // offset can swing behind the sphere and clip through it. Include
            // the geometry's rendered radius (important for visually enlarged
            // moons) plus a small fixed fraction of that rendered radius. The
            // anchor distance deliberately does not grow with camera distance.
            // Read only the sphere geometry. bodyNode.boundingSphere also
            // contains the scaled label child, which creates a feedback loop:
            // the growing label enlarges the bound and pushes itself away.
            let geometryRadius = bodyNode.geometry.map {
                CGFloat($0.boundingSphere.radius)
            } ?? object.radius
            let renderedRadius = max(object.radius, geometryRadius)
            let labelClearance = renderedRadius *
                DistanceMarkerTuning.labelSurfaceClearanceFraction
            let markerWorldPosition = SCNVector3(
                bodyPosition.x + screenUp.x * (renderedRadius + labelClearance),
                bodyPosition.y + screenUp.y * (renderedRadius + labelClearance),
                bodyPosition.z + screenUp.z * (renderedRadius + labelClearance)
            )
            markerNode.position = markerNode.parent?.presentation.convertPosition(
                markerWorldPosition,
                from: nil
            ) ?? markerNode.position
        }

        // Reconcile every marker, including duplicated or newly streamed moon
        // markers, on every rendered frame. A one-time unlock reset could miss
        // a marker added after that transition and leave its old red material
        // visible. This invariant permits exactly the active target to be red.
        synchronizeMarkerColors()

        SCNTransaction.commit()

        if let currentStarSystem, currentStarSystem != .solarSystem {
            let detailedBeltIDs = Set(
                StarfieldSceneFactory.streamingBeltDefinitions(for: currentStarSystem)
                    .filter { definition in
                        activeBeltSectorRoots.keys.contains {
                            $0.hasPrefix("\(definition.id)-")
                        }
                    }
                    .map(\.id)
            )
            StarfieldSceneFactory.updateCataloguedBeltAppearance(
                for: currentStarSystem,
                cameraPosition: renderedCameraPosition,
                in: scene,
                hiddenBeltIDs: detailedBeltIDs
            )
        }
        updateDetailedAsteroidMarkers(cameraPosition: cameraPosition)
    }

    private func updateDetailedAsteroidMarkers(cameraPosition: SCNVector3) {
        // Asteroid markers are deliberately tiny, unlabeled white points. Their
        // local authored radius is only a fraction of the asteroid radius, and
        // this inverse-radius compensation keeps that point the same apparent
        // size on screen regardless of viewing distance.
        for sectorRoot in activeBeltSectorRoots.values {
            for reference in StarfieldSceneFactory.detailedAsteroidReferences(in: sectorRoot) {
                let distance = max(
                    distanceBetween(cameraPosition, reference.body.worldPosition),
                    0.0000001
                )
                let markerScale =
                    distance * DistanceMarkerTuning.asteroidMarkerScreenRadiusPerDistance /
                    max(
                        reference.renderedRadius *
                            StarfieldSceneFactory.asteroidMarkerRadiusFraction,
                        0.000000000001
                    )
                reference.marker.scale = SCNVector3(
                    markerScale,
                    markerScale,
                    markerScale
                )
            }
        }
    }

    private func updateLoadedSatelliteSystems(cameraPosition: SCNVector3) {
        // Loading begins well before moon rings become visible. Instead of
        // constructing an entire moon system on the threshold frame, the
        // moons are queued and built one per display tick. By the time the
        // camera reaches the visible range, the assets are normally ready and
        // the transition is a smooth opacity change rather than a frame hitch.
        guard let scene else { return }

        for parentName in StarfieldSceneFactory.lazyMoonParentNames {
            guard let parentNode = scene.rootNode.childNode(withName: parentName, recursively: true) else { continue }
            let distanceToParent = distanceBetween(cameraPosition, parentNode.worldPosition)

            if distanceToParent <= StarfieldSceneFactory.satellitePreloadDistance {
                enqueueMoonSystemIfNeeded(parentName)
            } else if distanceToParent > StarfieldSceneFactory.satelliteUnloadDistance,
                      loadedMoonParentNames.contains(parentName) || moonParentsBeingPreloaded.contains(parentName) {
                pendingMoonLoads.removeAll { $0.parentName == parentName }
                StarfieldSceneFactory.removeMoons(for: parentName, from: parentNode)
                loadedMoonParentNames.remove(parentName)
                moonParentsBeingPreloaded.remove(parentName)
            }
        }
    }

    private func enqueueMoonSystemIfNeeded(_ parentName: String) {
        guard
            !loadedMoonParentNames.contains(parentName),
            !moonParentsBeingPreloaded.contains(parentName)
        else { return }

        let moonNames = StarfieldSceneFactory.moonNames(for: parentName)
        guard !moonNames.isEmpty else { return }
        moonParentsBeingPreloaded.insert(parentName)
        pendingMoonLoads.append(contentsOf: moonNames.map { (parentName, $0) })
    }

    private func processNextPendingMoonLoad() {
        // One queued moon is created per frame. This caps main-thread scene
        // graph work and prevents large systems such as Jupiter or Saturn from
        // causing a noticeable pause when the camera crosses a distance gate.
        guard
            !pendingMoonLoads.isEmpty,
            let scene
        else { return }

        let pending = pendingMoonLoads.removeFirst()
        guard
            moonParentsBeingPreloaded.contains(pending.parentName),
            let parentNode = scene.rootNode.childNode(withName: pending.parentName, recursively: true)
        else { return }

        StarfieldSceneFactory.addMoon(named: pending.moonName, to: parentNode)
        StarfieldSceneFactory.applySimulationTime(
            currentSimulationElapsedSeconds,
            simulationDate: currentSimulationDate,
            simulationMode: currentSimulationMode,
            to: scene
        )

        if !pendingMoonLoads.contains(where: { $0.parentName == pending.parentName }) {
            moonParentsBeingPreloaded.remove(pending.parentName)
            loadedMoonParentNames.insert(pending.parentName)
        }
    }

    private func updateSatelliteOrbitVisibility(cameraPosition: SCNVector3) {
        // Moon orbit guides are useful only when the user is near the planet
        // they belong to. Keeping them hidden at solar-system scale prevents
        // the outer planet systems from turning into dense unreadable rings.
        // The visible guides are Horizons-derived ephemeris trajectories, while
        // legacy circular rings stay hidden.
        guard let scene else { return }

        for moon in StarfieldSceneFactory.satelliteMoons {
            scene.rootNode
                .childNode(withName: moon.orbitRingName, recursively: true)?
                .opacity = 0

            guard let fadeProgress = satelliteAppearanceProgress(
                for: moon,
                cameraPosition: cameraPosition
            ) else { continue }
            scene.rootNode
                .childNode(withName: moon.ephemerisTrajectoryName, recursively: true)?
                .opacity = fadeProgress
            scene.rootNode
                .childNode(withName: moon.name, recursively: true)?
                .opacity = fadeProgress
        }
    }

    private func satelliteAppearanceProgress(
        for moon: StarfieldSceneFactory.PlanetMoon,
        cameraPosition: SCNVector3
    ) -> CGFloat? {
        guard
            let scene,
            let parentNode = scene.rootNode.childNode(
                withName: moon.parentName,
                recursively: true
            )
        else { return nil }

        let distanceToParent = distanceBetween(
            cameraPosition,
            parentNode.presentation.worldPosition
        )
        return min(
            max(
                (StarfieldSceneFactory.satelliteOrbitVisibilityDistance - distanceToParent) /
                    StarfieldSceneFactory.satelliteAppearanceFadeDistance,
                0
            ),
            1
        )
    }

    // MARK: Asteroid and Kuiper Belt Streaming
    // The distant belts are permanent single-draw point clouds. This method
    // handles only the nearby detail layer: deterministic angular sectors are
    // generated as the camera approaches and discarded after it leaves.
    private func updateAsteroidBeltStreamingIfNeeded(cameraPosition: SCNVector3, at now: Date) {
        guard
            now.timeIntervalSince(lastBeltStreamingUpdate) >= AsteroidStreamingTuning.updateInterval,
            let currentStarSystem,
            let scene
        else { return }
        lastBeltStreamingUpdate = now

        let definitions = StarfieldSceneFactory.streamingBeltDefinitions(
            for: currentStarSystem
        )
        guard !definitions.isEmpty else { return }

        let systemRoot: SCNNode
        let systemCameraPosition: SCNVector3
        if currentStarSystem == .solarSystem {
            guard let root = scene.rootNode.childNode(
                withName: "Centered Solar System Model",
                recursively: true
            ) else { return }
            systemRoot = root
            // Solar-system sectors use heliocentric coordinates even after
            // the rendered root has been moved by floating-origin rebasing.
            systemCameraPosition = root.presentation.convertPosition(
                cameraPosition,
                from: scene.rootNode
            )
        } else {
            guard
                let system = StarfieldSceneFactory.cataloguedSystem(for: currentStarSystem),
                let root = scene.rootNode.childNode(
                    withName: system.rootName,
                    recursively: true
                )
            else { return }
            systemRoot = root
            let renderedLocalCamera = root.presentation.convertPosition(
                cameraPosition,
                from: scene.rootNode
            )
            let logicalOrigin = StarfieldSceneFactory.cataloguedRenderOrigin(
                for: currentStarSystem,
                in: scene
            )
            systemCameraPosition = SCNVector3(
                renderedLocalCamera.x + CGFloat(logicalOrigin.x),
                renderedLocalCamera.y + CGFloat(logicalOrigin.y),
                renderedLocalCamera.z + CGFloat(logicalOrigin.z)
            )
        }
        let systemCameraDistance = sqrt(
            systemCameraPosition.x * systemCameraPosition.x +
                systemCameraPosition.y * systemCameraPosition.y +
                systemCameraPosition.z * systemCameraPosition.z
        )

        var desiredSectorKeys = Set<String>()
        var firstMissingSector: (definition: StarfieldSceneFactory.BeltDefinition, index: Int, key: String)?
        var detailedBeltIDs = Set<String>()

        for definition in definitions {
            // Calculate proximity and sector angle in the belt's own orbital
            // plane. This is identical to the Solar System for zero tilt, but
            // is essential for inclined catalogue belts such as Epsilon Eridani.
            let beltCameraPosition = StarfieldSceneFactory.beltLocalPosition(
                for: systemCameraPosition,
                definition: definition
            )
            let radialDistance = sqrt(
                beltCameraPosition.x * beltCameraPosition.x +
                    beltCameraPosition.z * beltCameraPosition.z
            )
            let radialDistanceToBand: CGFloat
            if radialDistance < definition.innerRadius {
                radialDistanceToBand = definition.innerRadius - radialDistance
            } else if radialDistance > definition.outerRadius {
                radialDistanceToBand = radialDistance - definition.outerRadius
            } else {
                radialDistanceToBand = 0
            }
            let verticalDistanceToBand = max(abs(beltCameraPosition.y) - definition.verticalHalfThickness, 0)
            let distanceToBelt = sqrt(
                radialDistanceToBand * radialDistanceToBand +
                    verticalDistanceToBand * verticalDistanceToBand
            )

            guard distanceToBelt <= definition.detailLoadDistance else {
                activeBeltDetailLevels.removeValue(forKey: definition.id)
                continue
            }
            detailedBeltIDs.insert(definition.id)

            let rawAngle = atan2(beltCameraPosition.z, beltCameraPosition.x)
            let sourceAngle = rawAngle + StarfieldSceneFactory.beltRotationAngle(
                for: definition,
                elapsedSeconds: currentSimulationElapsedSeconds
            )
            let fullTurn = CGFloat.pi * 2
            let angleRemainder = sourceAngle.truncatingRemainder(dividingBy: fullTurn)
            let normalizedAngle = angleRemainder < 0 ? angleRemainder + fullTurn : angleRemainder
            let centerSector = Int(
                floor(normalizedAngle / (.pi * 2) * CGFloat(definition.sectorCount))
            ) % definition.sectorCount
            // Separate enter/exit thresholds prevent tiny distance changes
            // from swapping asteroid meshes back and forth near the LOD edge.
            let wasHighDetail = activeBeltDetailLevels[definition.id] ?? false
            let highDetail = wasHighDetail
                ? distanceToBelt <= definition.highDetailDistance * 1.20
                : distanceToBelt <= definition.highDetailDistance * 0.85

            if activeBeltDetailLevels[definition.id] != highDetail {
                activeBeltDetailLevels[definition.id] = highDetail
                for (key, root) in activeBeltSectorRoots where key.hasPrefix("\(definition.id)-") {
                    StarfieldSceneFactory.setDetailedAsteroidGeometry(
                        in: root,
                        highDetail: highDetail
                    )
                }
            }

            for offset in -AsteroidStreamingTuning.neighboringSectorCount...AsteroidStreamingTuning.neighboringSectorCount {
                let sectorIndex = (
                    centerSector + offset + definition.sectorCount
                ) % definition.sectorCount
                let key = "\(definition.id)-\(sectorIndex)"
                desiredSectorKeys.insert(key)
                if activeBeltSectorRoots[key] == nil, firstMissingSector == nil {
                    firstMissingSector = (definition, sectorIndex, key)
                }
            }
        }

        let obsoleteSectorKeys = activeBeltSectorRoots.keys.filter {
            !desiredSectorKeys.contains($0)
        }
        for key in obsoleteSectorKeys {
            activeBeltSectorRoots[key]?.removeFromParentNode()
            activeBeltSectorRoots.removeValue(forKey: key)
        }

        // Only one sector is constructed per streaming update. Each sector is
        // regenerated from its stable seed, so no asteroid records are stored.
        if let missing = firstMissingSector {
            let highDetail = activeBeltDetailLevels[missing.definition.id] ?? false
            let root = StarfieldSceneFactory.makeDetailedAsteroidSector(
                for: missing.definition,
                sectorIndex: missing.index,
                highDetail: highDetail
            )
            // Rotation roots are nested below each belt's orbital-plane node.
            // Only publish a sector as active after it has actually entered
            // the scene; otherwise the distant point cloud would be hidden
            // while the detailed asteroids remained in an unattached tree.
            if StarfieldSceneFactory.attachDetailedAsteroidSector(
                root,
                for: missing.definition,
                to: systemRoot
            ) {
                activeBeltSectorRoots[missing.key] = root
            }
        }

        // Once detailed objects begin rendering, remove the point-cloud version
        // of that belt so the two representations never visually overlap.
        for definition in definitions {
            let hasLoadedDetailedSector = activeBeltSectorRoots.keys.contains {
                $0.hasPrefix("\(definition.id)-")
            }
            StarfieldSceneFactory.updateDistantBeltAppearance(
                !detailedBeltIDs.contains(definition.id) || !hasLoadedDetailedSector,
                definition: definition,
                heliocentricCameraDistance: systemCameraDistance,
                in: scene
            )
        }
    }

    private func rebaseSceneAroundCameraIfNeeded() {
        guard let currentStarSystem, let scene, let camera = navigationCamera else { return }

        let cameraPosition = camera.position
        let distanceFromRenderOrigin = sqrt(
            cameraPosition.x * cameraPosition.x +
                cameraPosition.y * cameraPosition.y +
                cameraPosition.z * cameraPosition.z
        )
        guard distanceFromRenderOrigin > 0.25 else { return }

        if currentStarSystem != .solarSystem {
            SCNTransaction.begin()
            SCNTransaction.animationDuration = 0
            SCNTransaction.disableActions = true
            StarfieldSceneFactory.rebaseCataloguedSystem(
                currentStarSystem,
                in: scene,
                by: cameraPosition
            )
            camera.position = SCNVector3Zero
            StarfieldSceneFactory.moveSkySphere(in: scene, to: SCNVector3Zero)
            SCNTransaction.commit()
            SCNTransaction.flush()
            return
        }

        guard let solarSystem = scene.rootNode.childNode(
                withName: "Centered Solar System Model",
                recursively: true
            ) else { return }

        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0
        SCNTransaction.disableActions = true
        solarSystem.position = SCNVector3(
            solarSystem.position.x - cameraPosition.x,
            solarSystem.position.y - cameraPosition.y,
            solarSystem.position.z - cameraPosition.z
        )
        camera.position = SCNVector3Zero
        StarfieldSceneFactory.moveSkySphere(in: scene, to: SCNVector3Zero)
        SCNTransaction.commit()
        SCNTransaction.flush()
    }

    private func lockCamera(to targetName: String) {
        // Locking now comes only from the SwiftUI side menu. When a body is
        // selected, the camera moves close enough to see it, stores that local
        // offset, and then follows the body's current simulation position
        // until the menu toggle is turned off.
        guard
            let cam = navigationCamera,
            let target = lockedTarget(named: targetName, from: cam.presentation.position)
        else { return }

        let standoff = CameraMovementLimits.lockStandoff(for: target.radius)
        cam.camera?.zNear = StarfieldSceneFactory.lockedCameraNearPlane(
            for: target.radius
        )
        let retreatDirection = normalized(SCNVector3(
            cam.presentation.position.x - target.position.x,
            cam.presentation.position.y - target.position.y,
            cam.presentation.position.z - target.position.z
        ))
        let safeRetreatDirection = isZero(retreatDirection) ? SCNVector3(0, 0, 1) : retreatDirection

        let initialOffset = SCNVector3(
            safeRetreatDirection.x * standoff,
            safeRetreatDirection.y * standoff,
            safeRetreatDirection.z * standoff
        )
        cam.position = SCNVector3(
            target.position.x + safeRetreatDirection.x * standoff,
            target.position.y + safeRetreatDirection.y * standoff,
            target.position.z + safeRetreatDirection.z * standoff
        )
        // Publish the offset before the target name so the renderer can never
        // observe a new high-speed target paired with a stale offset.
        lockedCameraOffset = initialOffset
        forwardLockTargetName = targetName
        orientCamera(toward: target.position)
        StarfieldSceneFactory.moveSkySphere(in: scene, to: cam.position)
    }

    private func updateLockedCameraPosition() {
        guard
            let targetName = forwardLockTargetName,
            let offset = lockedCameraOffset,
            let cam = navigationCamera,
            let target = lockedTarget(named: targetName, from: cam.presentation.position)
        else { return }

        cam.position = SCNVector3(
            target.position.x + offset.x,
            target.position.y + offset.y,
            target.position.z + offset.z
        )
        StarfieldSceneFactory.moveSkySphere(in: scene, to: cam.position)
    }

    private func refreshLockedCameraOffset() {
        guard
            let targetName = forwardLockTargetName,
            let cam = navigationCamera,
            let target = lockedTarget(named: targetName, from: cam.presentation.position)
        else { return }

        lockedCameraOffset = SCNVector3(
            cam.position.x - target.position.x,
            cam.position.y - target.position.y,
            cam.position.z - target.position.z
        )
    }

    private func updateLockedCameraAim() {
        guard
            let targetName = forwardLockTargetName,
            let cam = navigationCamera,
            let target = lockedTarget(named: targetName, from: cam.presentation.position)
        else { return }

        orientCamera(toward: target.position)
    }

    private func lockedTarget(named targetName: String, from cameraPosition: SCNVector3) -> (position: SCNVector3, radius: CGFloat, surfaceDistance: CGFloat, direction: SCNVector3)? {
        guard
            let scene,
            let object = StarfieldSceneFactory.navigationObjects(in: scene).first(where: { $0.nodeName == targetName }),
            let node = scene.rootNode.childNode(withName: object.nodeName, recursively: true)
        else { return nil }

        let objectPosition = node.presentation.worldPosition
        let toObject = SCNVector3(
            objectPosition.x - cameraPosition.x,
            objectPosition.y - cameraPosition.y,
            objectPosition.z - cameraPosition.z
        )
        let centerDistance = distanceBetween(cameraPosition, objectPosition)
        return (
            objectPosition,
            object.radius,
            centerDistance - object.radius,
            normalized(toObject)
        )
    }

    private func orientCamera(toward targetPosition: SCNVector3) {
        guard let cam = navigationCamera else { return }
        let direction = normalized(SCNVector3(
            targetPosition.x - cam.position.x,
            targetPosition.y - cam.position.y,
            targetPosition.z - cam.position.z
        ))
        guard !isZero(direction) else { return }

        pitch = asin(min(max(direction.y, -1), 1))
        yaw = atan2(-direction.x, -direction.z)
        cam.eulerAngles = SCNVector3(pitch, yaw, 0)
    }

    private func updateMarkerColor(_ markerNode: SCNNode, locked: Bool) {
        let color = locked
            ? StarfieldSceneFactory.markerLockedColor
            : StarfieldSceneFactory.markerUnlockedColor
        markerNode.enumerateChildNodes { node, _ in
            node.geometry?.materials.forEach { material in
                material.diffuse.contents = color
                material.emission.contents = color
            }
        }
    }

    private func synchronizeMarkerColors() {
        // This renderer callback is the only runtime writer of marker material
        // colors. Creation starts markers white; every rendered frame then
        // derives red/white solely from the synchronized active target.
        let lockedMarkerName = forwardLockTargetName.map { "\($0) Distance Marker" }
        scene?.rootNode.enumerateChildNodes { [weak self] node, _ in
            guard node.name?.hasSuffix(" Distance Marker") == true else { return }
            self?.updateMarkerColor(node, locked: node.name == lockedMarkerName)
        }
    }

    // MARK: Camera Translation
    // Movement is converted from local camera space into world space, so W
    // always moves where the camera is facing and A/D strafe relative to view.
    private func worldDirection(for vector: SCNVector3) -> SCNVector3 {
        guard let cam = navigationCamera else { return SCNVector3Zero }
        let transform = cam.transform

        let right = SCNVector3(transform.m11, transform.m12, transform.m13)
        let up = SCNVector3(transform.m21, transform.m22, transform.m23)
        let forward = SCNVector3(-transform.m31, -transform.m32, -transform.m33)
        let direction = SCNVector3(
            right.x * vector.x + up.x * vector.y + forward.x * -vector.z,
            right.y * vector.x + up.y * vector.y + forward.y * -vector.z,
            right.z * vector.x + up.z * vector.y + forward.z * -vector.z
        )
        return normalized(direction)
    }

    private func move(inWorldDirection direction: SCNVector3, distance: CGFloat) {
        guard let cam = navigationCamera else { return }
        let proposedPosition = SCNVector3(
            cam.position.x + direction.x * distance,
            cam.position.y + direction.y * distance,
            cam.position.z + direction.z * distance
        )
        cam.position = constrainedCameraPosition(proposedPosition)

        // The sky sphere moves at the same rate as the camera, so the viewer
        // can fly forever without reaching or clipping through the skybox edge.
        StarfieldSceneFactory.moveSkySphere(in: scene, to: cam.position)
    }

    private func moveLockedCamera(inWorldDirection direction: SCNVector3, distance: CGFloat) {
        guard
            forwardLockTargetName != nil,
            let offset = lockedCameraOffset
        else { return }

        // Input changes only the target-relative offset. The renderer is the
        // sole place that combines this with the probe's absolute position,
        // preventing a high-warp probe update from landing between those two
        // operations and throwing the camera across the scene.
        lockedCameraOffset = CameraMovementLimits.translatedLockOffset(
            offset,
            direction: direction,
            distance: distance
        )
    }

    private func constrainedCameraPosition(_ proposedPosition: SCNVector3) -> SCNVector3 {
        var proposedPosition = proposedPosition
        // The floating origin keeps camera.position near zero, so enforce the
        // boundary after converting into true heliocentric coordinates.
        if currentStarSystem == .solarSystem,
           let scene,
           let solarSystem = scene.rootNode.childNode(
               withName: "Centered Solar System Model",
               recursively: true
           ) {
            var heliocentricPosition = solarSystem.convertPosition(
                proposedPosition,
                from: scene.rootNode
            )
            let solarDistance = sqrt(
                heliocentricPosition.x * heliocentricPosition.x +
                    heliocentricPosition.y * heliocentricPosition.y +
                    heliocentricPosition.z * heliocentricPosition.z
            )
            if solarDistance > StarfieldSceneFactory.maximumSolarDistance {
                let scale = StarfieldSceneFactory.maximumSolarDistance / solarDistance
                heliocentricPosition = SCNVector3(
                    heliocentricPosition.x * scale,
                    heliocentricPosition.y * scale,
                    heliocentricPosition.z * scale
                )
                proposedPosition = scene.rootNode.convertPosition(
                    heliocentricPosition,
                    from: solarSystem
                )
            }
        } else if let currentStarSystem,
                  let scene,
                  currentStarSystem != .solarSystem {
            let origin = StarfieldSceneFactory.cataloguedRenderOrigin(
                for: currentStarSystem,
                in: scene
            )
            var absolutePosition = SIMD3<Double>(
                origin.x + Double(proposedPosition.x),
                origin.y + Double(proposedPosition.y),
                origin.z + Double(proposedPosition.z)
            )
            let distance = simd_length(absolutePosition)
            let maximumDistance = Double(
                StarfieldSceneFactory.maximumNavigationDistance(for: currentStarSystem)
            )
            if distance > maximumDistance {
                absolutePosition *= maximumDistance / distance
                proposedPosition = SCNVector3(
                    CGFloat(absolutePosition.x - origin.x),
                    CGFloat(absolutePosition.y - origin.y),
                    CGFloat(absolutePosition.z - origin.z)
                )
            }
        }

        return proposedPosition
    }

    private func normalized(_ vector: SCNVector3) -> SCNVector3 {
        let length = sqrt(vector.x * vector.x + vector.y * vector.y + vector.z * vector.z)
        guard length > 0 else { return SCNVector3Zero }
        return SCNVector3(vector.x / length, vector.y / length, vector.z / length)
    }

    private func isZero(_ vector: SCNVector3) -> Bool {
        abs(vector.x) < 0.0000001 &&
            abs(vector.y) < 0.0000001 &&
            abs(vector.z) < 0.0000001
    }

    private func dot(_ first: SCNVector3, _ second: SCNVector3) -> CGFloat {
        first.x * second.x + first.y * second.y + first.z * second.z
    }

    // MARK: Keyboard Layout
    // These are hardware key codes for QWERTY WASD navigation on macOS.
    private static let keyA: UInt16 = 0
    private static let keyS: UInt16 = 1
    private static let keyD: UInt16 = 2
    private static let keyW: UInt16 = 13
    private static let keyQ: UInt16 = 12
    private static let keyE: UInt16 = 14
    private static let movementKeyCodes: Set<UInt16> = [keyW, keyA, keyS, keyD, keyQ, keyE]
}
#endif

// MARK: - Scene Factory, Skybox, and Solar-System Model
enum StarfieldSceneFactory {
    // Unit scale: 1 SceneKit unit in this simulation equals 1 astronomical
    // unit in real life. Planet radii, the Sun radius, and orbit distances are
    // all expressed directly in AU.
    static let starfieldSideLength: CGFloat = 160
    static let skyboxRadius = starfieldSideLength / 2
    static let cameraSpawnPosition = SCNVector3(0, 0.02, 0.12)
    static let kilometersPerAstronomicalUnit: CGFloat = 149_597_870.7
    static let maximumSolarDistance: CGFloat = 500
    static let maximumCataloguedSystemRenderDistance: CGFloat = 35_000
    static let satelliteOrbitVisibilityDistance: CGFloat = 0.5
    static let satelliteAppearanceFadeDistance: CGFloat = 0.08
    static let satellitePreloadDistance: CGFloat = 1.5
    static let satelliteUnloadDistance: CGFloat = 1.75
    static let moonOrbitSegmentCount = 128
    static let minimumRenderedMoonRadius: CGFloat = 0.000003
    // Effective deployed physical radii remain available as metadata. Replay
    // models use a common enlarged display envelope below so metre-scale craft
    // remain recognizable against astronomical-unit coordinates.
    static let missionSpacecraftPhysicalRadiusMeters: [SimulationMode: CGFloat] = [
        .voyager1: 10,
        .voyager2: 10,
        .marsCuriosity: 2.3,
        .cassiniHuygens: 5.5,
    ]
    static let missionSpacecraftRenderedDiameterKilometers: CGFloat = 10
    static let missionSpacecraftModelResourceNames: [SimulationMode: String] = [
        .voyager1: "Voyager",
        .voyager2: "Voyager",
        .marsCuriosity: "Curiosity",
        .cassiniHuygens: "Cassini-Huygens",
    ]
    private static let skySphereNodeName = "Spherical Star Skybox"
    private static let astronomicalUnitScale: CGFloat = 1
    private static let sunRadius: CGFloat = 0.00465047
    // NASA's adopted photospheric rotation at roughly 16° solar latitude.
    // The Sun rotates differentially (about 25 days at the equator and about
    // 36 at the poles), so a rigid SceneKit sphere uses the 25.4-day standard.
    private static let sunRotationDuration: TimeInterval = days(25.4)
    static let asteroidMarkerRadiusFraction: CGFloat = 0.03
    static let defaultCameraNearPlane: Double = 0.000001

    static func missionSpacecraftRenderedRadius(for simulationMode: SimulationMode) -> CGFloat {
        _ = missionSpacecraftPhysicalRadiusMeters[simulationMode]
        return (missionSpacecraftRenderedDiameterKilometers / 2) /
            kilometersPerAstronomicalUnit
    }

    static func lockedCameraNearPlane(for objectRadius: CGFloat) -> Double {
        min(defaultCameraNearPlane, max(Double(objectRadius * 0.25), 1e-12))
    }

    /// Records the heliocentric route each moon has already travelled while
    /// the option is enabled. The geometry lives under the stable Solar System
    /// root rather than a moving planet or moon anchor, so a planet carries its
    /// moons away from the trail instead of carrying the trail along with it.
    final class MoonTrailController {
        private struct TimedPosition {
            let date: Date
            let position: SCNVector3
        }

        private static let samplesPerMoonOrbit: TimeInterval = 120
        private static let maximumSampleInterval: TimeInterval = 3_600
        private static let initialHistoryOrbitFraction: TimeInterval = 0.35
        private static let initialHistorySampleCount = 64
        private static let maximumSamplesPerUpdate = 64
        private static let maximumHistorySampleCount = 4_096
        private let positionProvider: (PlanetMoon, Date) -> SCNVector3?
        // SwiftUI changes requestedEnabled on the main thread, while SceneKit
        // calls update from its renderer thread. The lock protects only this
        // tiny control snapshot; geometry/history work is never performed
        // while holding it, so a high-warp frame cannot freeze the toggle.
        private let controlLock = NSLock()
        private var requestedEnabled = false
        private var resetGeneration = 0
        private var appliedResetGeneration = 0
        private var histories: [String: [TimedPosition]] = [:]
        private(set) var isEnabled = false

        init(positionProvider: @escaping (PlanetMoon, Date) -> SCNVector3?) {
            self.positionProvider = positionProvider
        }

        convenience init() {
            self.init { moon, date in
                SolarSystemEphemerisStore.shared.scenePosition(
                    for: moon.name,
                    date: date
                )
            }
        }

        func setEnabled(_ enabled: Bool, in scene: SCNScene?) {
            // Do not touch SceneKit here. Removing geometry from SwiftUI while
            // the renderer is encoding that geometry can stall or crash when
            // many moon trails are active. update(in:at:) applies this request
            // at the start of the next safe renderer frame.
            _ = scene
            controlLock.lock()
            requestedEnabled = enabled
            controlLock.unlock()
        }

        /// Clears scene-specific samples while preserving the user's toggle
        /// through a normal Reset. The SwiftUI mode gate disables the feature
        /// separately whenever the scene is not the live Solar System.
        func reset(in scene: SCNScene?) {
            // The caller replaces the scene immediately afterward. Mark the
            // renderer-owned history stale instead of traversing the old scene
            // concurrently with its final frame.
            _ = scene
            controlLock.lock()
            resetGeneration &+= 1
            controlLock.unlock()
        }

        func update(
            in scene: SCNScene?,
            at date: Date
        ) {
            controlLock.lock()
            let shouldBeEnabled = requestedEnabled
            let requestedResetGeneration = resetGeneration
            controlLock.unlock()

            if requestedResetGeneration != appliedResetGeneration {
                histories.removeAll(keepingCapacity: shouldBeEnabled)
                removeTrailNodes(from: scene)
                appliedResetGeneration = requestedResetGeneration
            }

            if shouldBeEnabled != isEnabled {
                isEnabled = shouldBeEnabled
                histories.removeAll(keepingCapacity: shouldBeEnabled)
                if !shouldBeEnabled {
                    removeTrailNodes(from: scene)
                }
            }

            guard
                isEnabled,
                let scene,
                let solarSystem = scene.rootNode.childNode(
                    withName: "Centered Solar System Model",
                    recursively: true
                )
            else { return }

            for moon in satelliteMoons {
                let trailName = Self.nodeName(for: moon.name)
                guard scene.rootNode.childNode(
                    withName: moon.parentName,
                    recursively: true
                ) != nil else { continue }

                // Distance-marker opacity already contains the correct inner
                // or outer planet fade. Sharing it makes every moon trail stay
                // visible for exactly as long as its planet's name tag.
                let markerName = "\(moon.parentName) Distance Marker"
                let visibility = scene.rootNode.childNode(
                    withName: markerName,
                    recursively: true
                )?.opacity ?? 0

                if appendSamples(for: moon, through: date) {
                    let positions = histories[moon.name, default: []].map(\.position)
                    guard positions.count >= 2 else { continue }
                    let geometry = moonTrailGeometry(
                        positions: positions,
                        color: sceneColor(
                            red: 0.30,
                            green: 0.82,
                            blue: 1.0,
                            alpha: 0.95
                        )
                    )
                    if let trail = solarSystem.childNode(withName: trailName, recursively: false) {
                        trail.geometry = geometry
                    } else {
                        let trail = SCNNode(geometry: geometry)
                        trail.name = trailName
                        trail.renderingOrder = -4
                        solarSystem.addChildNode(trail)
                    }
                }

                solarSystem.childNode(withName: trailName, recursively: false)?.opacity = visibility
            }
        }

        static func nodeName(for moonName: String) -> String {
            "\(moonName) Motion Trail"
        }

        private func appendSamples(for moon: PlanetMoon, through date: Date) -> Bool {
            let period = abs(moon.orbitDuration)
            guard period > 0 else { return false }
            let sampleInterval = min(
                max(period / Self.samplesPerMoonOrbit, 1),
                Self.maximumSampleInterval
            )

            guard let last = histories[moon.name]?.last else {
                let duration = period * Self.initialHistoryOrbitFraction
                histories[moon.name] = (0..<Self.initialHistorySampleCount).compactMap { index in
                    let progress = Double(index) / Double(Self.initialHistorySampleCount - 1)
                    let sampleDate = date.addingTimeInterval(-duration * (1 - progress))
                    guard let position = positionProvider(moon, sampleDate) else { return nil }
                    return TimedPosition(date: sampleDate, position: position)
                }
                return true
            }

            let elapsed = date.timeIntervalSince(last.date)
            if elapsed < 0 {
                guard let position = positionProvider(moon, date) else { return false }
                histories[moon.name] = [TimedPosition(date: date, position: position)]
                return true
            }
            guard elapsed >= sampleInterval else { return false }

            let newSampleCount = min(
                max(Int(floor(elapsed / sampleInterval)), 1),
                Self.maximumSamplesPerUpdate
            )
            var history = histories[moon.name, default: []]
            for index in 1...newSampleCount {
                let sampleDate = last.date.addingTimeInterval(
                    elapsed * Double(index) / Double(newSampleCount)
                )
                if let position = positionProvider(moon, sampleDate) {
                    history.append(TimedPosition(date: sampleDate, position: position))
                }
            }
            while history.count > Self.maximumHistorySampleCount {
                let lastIndex = history.count - 1
                history = history.enumerated().compactMap { index, sample in
                    index == 0 || index == lastIndex || index.isMultiple(of: 2)
                        ? sample
                        : nil
                }
            }
            histories[moon.name] = history
            return true
        }

        private func removeTrailNodes(from scene: SCNScene?) {
            guard let scene else { return }
            let trailNames = Set(satelliteMoons.map { Self.nodeName(for: $0.name) })
            var trailNodes: [SCNNode] = []
            scene.rootNode.enumerateChildNodes { node, _ in
                if let name = node.name, trailNames.contains(name) {
                    trailNodes.append(node)
                }
            }

            SCNTransaction.begin()
            SCNTransaction.animationDuration = 0
            SCNTransaction.disableActions = true
            for trail in trailNodes {
                trail.opacity = 0
                trail.removeFromParentNode()
            }
            SCNTransaction.commit()
        }
    }

    struct DetailedAsteroidReference {
        // These references exist only for currently loaded sectors. They are
        // reconstructed with the sector and are never saved as asteroid data.
        let body: SCNNode
        let marker: SCNNode
        let renderedRadius: CGFloat
        let radius: CGFloat
    }

    struct BeltDefinition {
        // A belt stores only broad generation rules. Individual asteroid
        // positions are recreated from seed + sector + index whenever needed.
        let id: String
        let innerRadius: CGFloat
        let outerRadius: CGFloat
        let verticalHalfThickness: CGFloat
        let distantPointCount: Int
        let sectorCount: Int
        let detailedAsteroidsPerSector: Int
        let detailLoadDistance: CGFloat
        let highDetailDistance: CGFloat
        let minimumRenderedRadius: CGFloat
        let maximumRenderedRadius: CGFloat
        let seed: UInt64
        let color: (red: CGFloat, green: CGFloat, blue: CGFloat)
        var inclination: CGFloat = 0
        var longitudeOfAscendingNode: CGFloat = 0
        var centralMassSolar: Double = 1

        // The point cloud is a batched visual representation, so it rotates at
        // the area-weighted mean Keplerian rate of its real radial span.
        var representativeOrbitRadius: CGFloat {
            let numerator = outerRadius * outerRadius * outerRadius -
                innerRadius * innerRadius * innerRadius
            let denominator = outerRadius * outerRadius - innerRadius * innerRadius
            return (2.0 / 3.0) * numerator / denominator
        }

        var representativeOrbitPeriod: TimeInterval {
            let earthSiderealYear = 365.256_898_3 * 86_400.0
            return earthSiderealYear * sqrt(
                pow(Double(representativeOrbitRadius), 3) / centralMassSolar
            )
        }
    }

    // The main belt lies broadly between Mars and Jupiter. The Kuiper belt is
    // wider, thicker, and more diffuse beyond Neptune. Radii are in AU.
    static let beltDefinitions: [BeltDefinition] = [
        BeltDefinition(
            id: "Main Asteroid Belt",
            innerRadius: 2.1,
            outerRadius: 3.3,
            verticalHalfThickness: 0.12,
            distantPointCount: 5_500,
            sectorCount: 72,
            detailedAsteroidsPerSector: 42,
            detailLoadDistance: 0.18,
            highDetailDistance: 0.035,
            minimumRenderedRadius: 0.0000015,
            maximumRenderedRadius: 0.000009,
            seed: 0xA57E_2016,
            color: (0.58, 0.54, 0.48)
        ),
        BeltDefinition(
            id: "Kuiper Belt",
            innerRadius: 30.5,
            outerRadius: 50,
            verticalHalfThickness: 2.2,
            distantPointCount: 9_000,
            sectorCount: 96,
            detailedAsteroidsPerSector: 34,
            detailLoadDistance: 1.8,
            highDetailDistance: 0.12,
            minimumRenderedRadius: 0.000002,
            maximumRenderedRadius: 0.000014,
            seed: 0x4B55_1E12,
            color: (0.60, 0.64, 0.68)
        )
    ]

    struct CataloguedOrbit {
        let semiMajorAxis: CGFloat
        let eccentricity: CGFloat
        let periodDays: Double
        let inclination: CGFloat
        let longitudeOfAscendingNode: CGFloat
        let argumentOfPeriapsis: CGFloat
        let periapsisJulianDay: Double
        let positionSign: CGFloat

        func position(at date: Date) -> SCNVector3 {
            let precise = precisePosition(at: date)
            return SCNVector3(
                CGFloat(precise.x),
                CGFloat(precise.y),
                CGFloat(precise.z)
            )
        }

        func position(
            at date: Date,
            relativeTo origin: SIMD3<Double>
        ) -> SCNVector3 {
            let precise = precisePosition(at: date) - origin
            return SCNVector3(
                CGFloat(precise.x),
                CGFloat(precise.y),
                CGFloat(precise.z)
            )
        }

        private func precisePosition(at date: Date) -> SIMD3<Double> {
            let julianDay = date.timeIntervalSince1970 / 86_400.0 + 2_440_587.5
            let meanAnomaly = normalizedAngle(
                (julianDay - periapsisJulianDay) / periodDays * .pi * 2
            )
            let eccentricity = Double(self.eccentricity)
            var eccentricAnomaly = eccentricity < 0.8 ? meanAnomaly : .pi
            for _ in 0..<12 {
                eccentricAnomaly -= (
                    eccentricAnomaly - eccentricity * sin(eccentricAnomaly) - meanAnomaly
                ) / max(1 - eccentricity * cos(eccentricAnomaly), 0.000_001)
            }
            return precisePosition(eccentricAnomaly: eccentricAnomaly)
        }

        func ringPositions(sampleCount: Int = 512) -> [SCNVector3] {
            guard sampleCount >= 3 else { return [] }
            return (0...sampleCount).map { index in
                position(
                    eccentricAnomaly: CGFloat(index) / CGFloat(sampleCount) * .pi * 2
                )
            }
        }

        private func position(eccentricAnomaly: CGFloat) -> SCNVector3 {
            let precise = precisePosition(eccentricAnomaly: Double(eccentricAnomaly))
            return SCNVector3(CGFloat(precise.x), CGFloat(precise.y), CGFloat(precise.z))
        }

        private func precisePosition(eccentricAnomaly: Double) -> SIMD3<Double> {
            let semiMajorAxis = Double(self.semiMajorAxis)
            let eccentricity = Double(self.eccentricity)
            let orbitalX = semiMajorAxis * (cos(eccentricAnomaly) - eccentricity)
            let orbitalY = semiMajorAxis * sqrt(max(1 - eccentricity * eccentricity, 0)) *
                sin(eccentricAnomaly)
            let cosNode = cos(Double(longitudeOfAscendingNode))
            let sinNode = sin(Double(longitudeOfAscendingNode))
            let cosPeriapsis = cos(Double(argumentOfPeriapsis))
            let sinPeriapsis = sin(Double(argumentOfPeriapsis))
            let cosInclination = cos(Double(inclination))
            let sinInclination = sin(Double(inclination))
            let positionSign = Double(self.positionSign)
            let x = (
                (cosNode * cosPeriapsis - sinNode * sinPeriapsis * cosInclination) * orbitalX +
                    (-cosNode * sinPeriapsis - sinNode * cosPeriapsis * cosInclination) * orbitalY
            ) * positionSign
            let y = (
                (sinNode * cosPeriapsis + cosNode * sinPeriapsis * cosInclination) * orbitalX +
                    (-sinNode * sinPeriapsis + cosNode * cosPeriapsis * cosInclination) * orbitalY
            ) * positionSign
            let z = (
                sinPeriapsis * sinInclination * orbitalX +
                    cosPeriapsis * sinInclination * orbitalY
            ) * positionSign
            // Catalog elements use an astronomical XYZ frame; SceneKit uses Y
            // as up, matching the Horizons conversion elsewhere in this file.
            return SIMD3(x, z, y)
        }

        private func normalizedAngle(_ angle: Double) -> Double {
            let remainder = angle.truncatingRemainder(dividingBy: .pi * 2)
            return remainder >= 0 ? remainder : remainder + .pi * 2
        }
    }

    struct CataloguedStar {
        let name: String
        let radius: CGFloat
        let rotationDuration: TimeInterval?
        let color: (red: CGFloat, green: CGFloat, blue: CGFloat)
        let luminosityScale: CGFloat
        let orbit: CataloguedOrbit?
    }

    struct CataloguedPlanet {
        let name: String
        let hostStarName: String
        let radius: CGFloat
        let color: (red: CGFloat, green: CGFloat, blue: CGFloat)
        let orbit: CataloguedOrbit
        let rotationDuration: TimeInterval?
    }

    struct CataloguedSystem {
        let starSystem: StarSystem
        let rootName: String
        let stars: [CataloguedStar]
        let planets: [CataloguedPlanet]
        let belts: [BeltDefinition]
    }

    final class CataloguedSystemRootNode: SCNNode {
        var renderOrigin = SIMD3<Double>.zero

        override init() {
            super.init()
        }

        required init?(coder: NSCoder) {
            super.init(coder: coder)
        }
    }

    private static let earthRadiusAU: CGFloat = 6_371.0 / kilometersPerAstronomicalUnit
    static let solarRadiusAU: CGFloat = 695_700.0 / kilometersPerAstronomicalUnit

    // NASA Exoplanet Archive parameters are used for every confirmed planet
    // below. None of these radial-velocity planets has a measured radius, so
    // their rendered radii are explicitly visual mass-radius estimates;
    // candidate and false-positive planets are deliberately omitted.
    static var cataloguedSystems: [CataloguedSystem] {
        // Alpha Centauri A/B and Proxima use the three-star astrometric solution
        // from Akeson et al. (2021). Component semimajor axes are the measured
        // relative orbit divided about the system barycentre by stellar mass.
        let alphaPeriodDays = 79.762 * 365.256_898_3
        let alphaCommonOrbit = (
            eccentricity: CGFloat(0.51947),
            inclination: degrees(79.243),
            node: degrees(205.073),
            periapsis: degrees(231.519),
            epoch: 2_435_314.36
        )
        let proximaPeriodDays = 511_000.0 * 365.256_898_3
        // The Proxima solution places the next periapsis about 278 kyr after
        // the paper's 2019.5 reference epoch.
        let proximaPeriapsisJulianDay = 2_458_666.0 + 278_000.0 * 365.256_898_3
        // Sirius uses the dynamical/visual orbit of Bond et al. (2017).
        let siriusPeriodDays = 50.1284 * 365.256_898_3

        return [
            CataloguedSystem(
                starSystem: .alphaCentauri,
                rootName: "Centered Alpha Centauri System",
                stars: [
                    CataloguedStar(
                        name: "Alpha Centauri A",
                        radius: solarRadiusAU * 1.2175,
                        rotationDuration: days(28.4),
                        color: (1.0, 0.91, 0.68),
                        luminosityScale: 1.5059,
                        orbit: CataloguedOrbit(
                            semiMajorAxis: 10.6556,
                            eccentricity: alphaCommonOrbit.eccentricity,
                            periodDays: alphaPeriodDays,
                            inclination: alphaCommonOrbit.inclination,
                            longitudeOfAscendingNode: alphaCommonOrbit.node,
                            argumentOfPeriapsis: alphaCommonOrbit.periapsis,
                            periapsisJulianDay: alphaCommonOrbit.epoch,
                            positionSign: -1
                        )
                    ),
                    CataloguedStar(
                        name: "Alpha Centauri B",
                        radius: solarRadiusAU * 0.8591,
                        rotationDuration: days(36.2),
                        color: (1.0, 0.72, 0.39),
                        luminosityScale: 0.4981,
                        orbit: CataloguedOrbit(
                            semiMajorAxis: 12.6433,
                            eccentricity: alphaCommonOrbit.eccentricity,
                            periodDays: alphaPeriodDays,
                            inclination: alphaCommonOrbit.inclination,
                            longitudeOfAscendingNode: alphaCommonOrbit.node,
                            argumentOfPeriapsis: alphaCommonOrbit.periapsis,
                            periapsisJulianDay: alphaCommonOrbit.epoch,
                            positionSign: 1
                        )
                    ),
                    CataloguedStar(
                        name: "Proxima Centauri",
                        radius: solarRadiusAU * 0.141,
                        rotationDuration: days(83.2),
                        color: (1.0, 0.22, 0.10),
                        luminosityScale: 0.0017,
                        orbit: CataloguedOrbit(
                            semiMajorAxis: 8_200,
                            eccentricity: 0.497,
                            periodDays: proximaPeriodDays,
                            inclination: degrees(124.9),
                            longitudeOfAscendingNode: degrees(165),
                            argumentOfPeriapsis: degrees(151),
                            periapsisJulianDay: proximaPeriapsisJulianDay,
                            positionSign: 1
                        )
                    ),
                ],
                planets: [
                    cataloguedPlanet(
                        name: "Proxima Centauri d",
                        host: "Proxima Centauri",
                        radiusEarth: 0.692,
                        color: (0.62, 0.49, 0.40),
                        semiMajorAxis: 0.02881,
                        eccentricity: 0,
                        periodDays: 5.12338,
                        periapsisJulianDay: 2_460_557.55,
                        periapsisDegrees: 0
                    ),
                    cataloguedPlanet(
                        name: "Proxima Centauri b",
                        host: "Proxima Centauri",
                        radiusEarth: 1.020,
                        color: (0.23, 0.42, 0.58),
                        semiMajorAxis: 0.04848,
                        eccentricity: 0,
                        periodDays: 11.18465,
                        periapsisJulianDay: 2_460_548.59,
                        periapsisDegrees: 0
                    ),
                ],
                belts: []
            ),
            CataloguedSystem(
                starSystem: .barnardsStar,
                rootName: "Centered Barnard's Star System",
                stars: [CataloguedStar(
                    name: "Barnard's Star",
                    radius: solarRadiusAU * 0.185,
                    rotationDuration: days(142),
                    color: (1.0, 0.24, 0.11),
                    luminosityScale: 0.0035,
                    orbit: nil
                )],
                planets: [
                    cataloguedPlanet(name: "Barnard d", host: "Barnard's Star", radiusEarth: 0.694, color: (0.66, 0.50, 0.39), semiMajorAxis: 0.0188, eccentricity: 0.04, periodDays: 2.3402, periapsisJulianDay: 2_460_243.70, periapsisDegrees: -51.8),
                    cataloguedPlanet(name: "Barnard b", host: "Barnard's Star", radiusEarth: 0.720, color: (0.71, 0.54, 0.39), semiMajorAxis: 0.0229, eccentricity: 0.03, periodDays: 3.1542, periapsisJulianDay: 2_460_243.38, periapsisDegrees: 3.8),
                    cataloguedPlanet(name: "Barnard c", host: "Barnard's Star", radiusEarth: 0.743, color: (0.60, 0.47, 0.39), semiMajorAxis: 0.0274, eccentricity: 0.08, periodDays: 4.1244, periapsisJulianDay: 2_460_242.92, periapsisDegrees: 90.8),
                    cataloguedPlanet(name: "Barnard e", host: "Barnard's Star", radiusEarth: 0.637, color: (0.50, 0.42, 0.38), semiMajorAxis: 0.0381, eccentricity: 0.04, periodDays: 6.7392, periapsisJulianDay: 2_460_245.30, periapsisDegrees: -27.5),
                ],
                belts: []
            ),
            CataloguedSystem(
                starSystem: .sirius,
                rootName: "Centered Sirius System",
                stars: [
                    CataloguedStar(
                        name: "Sirius A",
                        radius: solarRadiusAU * 1.7144,
                        rotationDuration: days(5.5),
                        color: (0.72, 0.83, 1.0),
                        luminosityScale: 24.74,
                        orbit: CataloguedOrbit(semiMajorAxis: 6.53648, eccentricity: 0.59142, periodDays: siriusPeriodDays, inclination: degrees(136.336), longitudeOfAscendingNode: degrees(45.400), argumentOfPeriapsis: degrees(149.161), periapsisJulianDay: 2_449_562.0975, positionSign: -1)
                    ),
                    CataloguedStar(
                        name: "Sirius B",
                        radius: solarRadiusAU * 0.008098,
                        rotationDuration: nil,
                        color: (0.78, 0.88, 1.0),
                        luminosityScale: 0.02448,
                        orbit: CataloguedOrbit(semiMajorAxis: 13.2463, eccentricity: 0.59142, periodDays: siriusPeriodDays, inclination: degrees(136.336), longitudeOfAscendingNode: degrees(45.400), argumentOfPeriapsis: degrees(149.161), periapsisJulianDay: 2_449_562.0975, positionSign: 1)
                    ),
                ],
                planets: [],
                belts: []
            ),
            CataloguedSystem(
                starSystem: .epsilonEridani,
                rootName: "Centered Epsilon Eridani System",
                stars: [CataloguedStar(
                    name: "Epsilon Eridani",
                    radius: solarRadiusAU * 0.735,
                    rotationDuration: days(11.1),
                    color: (1.0, 0.63, 0.30),
                    luminosityScale: 0.34,
                    orbit: nil
                )],
                planets: [cataloguedPlanet(
                    name: "Epsilon Eridani b",
                    host: "Epsilon Eridani",
                    radiusEarth: 11.2,
                    color: (0.75, 0.59, 0.40),
                    semiMajorAxis: 3.53,
                    eccentricity: 0.06,
                    periodDays: 2_680,
                    periapsisJulianDay: 2_458_017.5,
                    periapsisDegrees: 268,
                    inclinationDegrees: 40,
                    ascendingNodeDegrees: 186
                )],
                belts: epsilonEridaniBelts
            ),
        ]
    }

    private static func cataloguedPlanet(
        name: String,
        host: String,
        radiusEarth: CGFloat,
        color: (CGFloat, CGFloat, CGFloat),
        semiMajorAxis: CGFloat,
        eccentricity: CGFloat,
        periodDays: Double,
        periapsisJulianDay: Double,
        periapsisDegrees: CGFloat,
        inclinationDegrees: CGFloat = 0,
        ascendingNodeDegrees: CGFloat = 0
    ) -> CataloguedPlanet {
        CataloguedPlanet(
            name: name,
            hostStarName: host,
            radius: earthRadiusAU * radiusEarth,
            color: (color.0, color.1, color.2),
            orbit: CataloguedOrbit(
                semiMajorAxis: semiMajorAxis,
                eccentricity: eccentricity,
                periodDays: periodDays,
                inclination: degrees(inclinationDegrees),
                longitudeOfAscendingNode: degrees(ascendingNodeDegrees),
                argumentOfPeriapsis: degrees(periapsisDegrees),
                periapsisJulianDay: periapsisJulianDay,
                positionSign: 1
            ),
            rotationDuration: nil
        )
    }

    private static var epsilonEridaniBelts: [BeltDefinition] {
        [
            BeltDefinition(id: "Epsilon Eridani Inner Belt", innerRadius: 2.5, outerRadius: 3.5, verticalHalfThickness: 0.12, distantPointCount: 4_200, sectorCount: 72, detailedAsteroidsPerSector: 42, detailLoadDistance: 0.18, highDetailDistance: 0.035, minimumRenderedRadius: 0.0000015, maximumRenderedRadius: 0.000009, seed: 0xE251_0003, color: (0.67, 0.57, 0.43), inclination: degrees(33.7), longitudeOfAscendingNode: degrees(-1.1), centralMassSolar: 0.82),
            BeltDefinition(id: "Epsilon Eridani Intermediate Belt", innerRadius: 18, outerRadius: 22, verticalHalfThickness: 0.65, distantPointCount: 5_500, sectorCount: 72, detailedAsteroidsPerSector: 38, detailLoadDistance: 0.8, highDetailDistance: 0.08, minimumRenderedRadius: 0.000002, maximumRenderedRadius: 0.000012, seed: 0xE251_0020, color: (0.58, 0.57, 0.54), inclination: degrees(33.7), longitudeOfAscendingNode: degrees(-1.1), centralMassSolar: 0.82),
            // ALMA's complete-disc fit places the cold belt at 69.6 AU with a
            // 10.5 AU FWHM. The radial limits below are those half-maximum
            // edges; all three rendered debris components use the measured
            // outer-disc plane because the warm belts are unresolved.
            BeltDefinition(id: "Epsilon Eridani Outer Comet Ring", innerRadius: 64.35, outerRadius: 74.85, verticalHalfThickness: 3.5, distantPointCount: 11_000, sectorCount: 96, detailedAsteroidsPerSector: 34, detailLoadDistance: 2.5, highDetailDistance: 0.2, minimumRenderedRadius: 0.000002, maximumRenderedRadius: 0.000014, seed: 0xE251_0090, color: (0.58, 0.64, 0.70), inclination: degrees(33.7), longitudeOfAscendingNode: degrees(-1.1), centralMassSolar: 0.82),
        ]
    }

    private struct DeterministicRandom {
        // SplitMix64 gives fast, repeatable random values without retaining an
        // object database. The same sector seed always recreates the same belt.
        private var state: UInt64

        init(seed: UInt64) {
            state = seed
        }

        mutating func nextUInt64() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var value = state
            value = (value ^ (value >> 30)) &* 0xBF58476D1CE4E5B9
            value = (value ^ (value >> 27)) &* 0x94D049BB133111EB
            return value ^ (value >> 31)
        }

        mutating func nextUnit() -> CGFloat {
            CGFloat(Double(nextUInt64() >> 11) / Double(1 << 53))
        }

        mutating func next(in range: ClosedRange<CGFloat>) -> CGFloat {
            range.lowerBound + nextUnit() * (range.upperBound - range.lowerBound)
        }
    }

    struct NavigationObject {
        // The camera speed system uses these bounds to measure how close the
        // viewer is to the visible surface of each major object in the model.
        let nodeName: String
        let radius: CGFloat
        let markerVisibilitySurfaceDistance: CGFloat?
        let isMoon: Bool

        var markerNodeName: String { "\(nodeName) Distance Marker" }
    }

    struct PlanetMoon {
        // PlanetMoon stores real-scale moon data in AU and seconds. The parent
        // name attaches each satellite to the correct planet node, while the
        // orbit/spin names let applySimulationTime update every moon from the
        // absolute simulation clock.
        let parentName: String
        let name: String
        let radius: CGFloat
        let orbitRadius: CGFloat
        let orbitDuration: TimeInterval
        let rotationDuration: TimeInterval
        let orbitTilt: SCNVector3
        let axialTilt: CGFloat

        var orbitSpinnerName: String { "\(name) Orbit Spinner" }
        var orbitRingName: String { "\(name) Orbit Ring" }
        var ephemerisOrbitAnchorName: String { "\(name) Ephemeris Orbit Anchor" }
        var ephemerisTrajectoryName: String { "\(name) Ephemeris Trajectory" }
    }

    static var coreNavigationObjects: [NavigationObject] {
        // The Sun plus every planet participates in adaptive camera speed.
        // Planet positions are animated, so InteractiveSCNView_macOS resolves
        // these names against live presentation nodes every movement frame.
        [NavigationObject(nodeName: "Sun", radius: sunRadius, markerVisibilitySurfaceDistance: nil, isMoon: false)] +
            Planet.modelPlanets.map { NavigationObject(nodeName: $0.name, radius: $0.visualRadius, markerVisibilitySurfaceDistance: nil, isMoon: false) }
    }

    static func navigationObjects(in scene: SCNScene) -> [NavigationObject] {
        // Runtime navigation includes the always-present Sun, planets, and
        // Earth's Moon, plus any lazily loaded moon nodes that currently exist
        // near the camera. Unloaded moons are not searched or considered for
        // speed, which avoids paying for objects that are not in the scene.
        if scene.rootNode.childNode(withName: "Sun", recursively: true) != nil {
            var objects = coreNavigationObjects + satelliteMoons.compactMap { moon in
                guard scene.rootNode.childNode(withName: moon.name, recursively: true) != nil else { return nil }
                return NavigationObject(
                    nodeName: moon.name,
                    radius: moon.radius,
                    markerVisibilitySurfaceDistance: satelliteOrbitVisibilityDistance,
                    isMoon: true
                )
            }
            if let spacecraftMode = SimulationMode.allCases.first(where: { mode in
                guard let spacecraftName = mode.spacecraftName else { return false }
                return scene.rootNode.childNode(
                    withName: spacecraftName,
                    recursively: true
                ) != nil
            }), let spacecraftName = spacecraftMode.spacecraftName {
                objects.append(NavigationObject(
                    nodeName: spacecraftName,
                    radius: missionSpacecraftRenderedRadius(for: spacecraftMode),
                    markerVisibilitySurfaceDistance: nil,
                    isMoon: false
                ))
            }
            return objects
        }

        guard let system = cataloguedSystems.first(where: {
            scene.rootNode.childNode(withName: $0.rootName, recursively: true) != nil
        }) else { return [] }

        return system.stars.map {
            NavigationObject(
                nodeName: $0.name,
                radius: $0.radius,
                markerVisibilitySurfaceDistance: nil,
                isMoon: false
            )
        } + system.planets.map {
            NavigationObject(
                nodeName: $0.name,
                radius: $0.radius,
                markerVisibilitySurfaceDistance: nil,
                isMoon: false
            )
        }
    }

    static func objectNames(
        for starSystem: StarSystem,
        simulationMode: SimulationMode = .regular
    ) -> [String] {
        // SwiftUI uses this list to build the lock-on side menu. It stays
        // intentionally small so the UI remains usable after adding many
        // lazily loaded moons to the 3D scene.
        guard starSystem == .solarSystem else {
            guard let system = cataloguedSystem(for: starSystem) else { return [] }
            return system.stars.map(\.name) + system.planets.map(\.name)
        }
        let regularObjects = ["Sun"] + Planet.modelPlanets.map(\.name) + ["Moon"]
        return simulationMode.spacecraftName.map { regularObjects + [$0] }
            ?? regularObjects
    }

    static var lazyMoonParentNames: [String] {
        []
    }

    static func moonNames(for parentName: String) -> [String] {
        satelliteMoons
            .filter { $0.parentName == parentName }
            .map(\.name)
    }

    static func cataloguedSystem(for starSystem: StarSystem) -> CataloguedSystem? {
        cataloguedSystems.first { $0.starSystem == starSystem }
    }

    static func streamingBeltDefinitions(for starSystem: StarSystem) -> [BeltDefinition] {
        starSystem == .solarSystem
            ? beltDefinitions
            : cataloguedSystem(for: starSystem)?.belts ?? []
    }

    static func maximumNavigationDistance(for starSystem: StarSystem) -> CGFloat {
        // Alpha Centauri needs a larger logical boundary because Proxima's
        // measured wide orbit reaches roughly 13,000 AU from the A/B pair.
        // The other systems retain the Solar System's 500 AU navigation limit.
        starSystem == .alphaCentauri ? 30_000 : maximumSolarDistance
    }

    static func cataloguedRenderOrigin(
        for starSystem: StarSystem,
        in scene: SCNScene
    ) -> SIMD3<Double> {
        guard
            let system = cataloguedSystem(for: starSystem),
            let root = scene.rootNode.childNode(
                withName: system.rootName,
                recursively: true
            ) as? CataloguedSystemRootNode
        else { return .zero }
        return root.renderOrigin
    }

    static func rebaseCataloguedSystem(
        _ starSystem: StarSystem,
        in scene: SCNScene,
        by offset: SCNVector3
    ) {
        guard
            let system = cataloguedSystem(for: starSystem),
            let root = scene.rootNode.childNode(
                withName: system.rootName,
                recursively: true
            ) as? CataloguedSystemRootNode
        else { return }
        let previousOrigin = cataloguedRenderOrigin(for: starSystem, in: scene)
        let nextOrigin = previousOrigin + SIMD3(
            Double(offset.x),
            Double(offset.y),
            Double(offset.z)
        )
        root.renderOrigin = nextOrigin

        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0
        SCNTransaction.disableActions = true
        for node in root.childNodes {
            node.position = SCNVector3(
                node.position.x - offset.x,
                node.position.y - offset.y,
                node.position.z - offset.z
            )
        }
        SCNTransaction.commit()
    }

    static func cataloguedSceneSpeedAUPerSecond(
        for objectName: String,
        date: Date,
        in scene: SCNScene
    ) -> CGFloat? {
        guard let system = cataloguedSystems.first(where: {
            scene.rootNode.childNode(withName: $0.rootName, recursively: true) != nil
        }) else { return nil }

        let interval: TimeInterval = 1
        let beforeDate = date.addingTimeInterval(-interval / 2)
        let afterDate = date.addingTimeInterval(interval / 2)
        func displacement(for orbit: CataloguedOrbit?) -> SCNVector3 {
            guard let orbit else { return SCNVector3Zero }
            let before = orbit.position(at: beforeDate)
            let after = orbit.position(at: afterDate)
            return SCNVector3(
                after.x - before.x,
                after.y - before.y,
                after.z - before.z
            )
        }

        let delta: SCNVector3
        if let star = system.stars.first(where: { $0.name == objectName }) {
            delta = displacement(for: star.orbit)
        } else if let planet = system.planets.first(where: { $0.name == objectName }) {
            let hostOrbit = system.stars
                .first(where: { $0.name == planet.hostStarName })?
                .orbit
            let hostDelta = displacement(for: hostOrbit)
            let localDelta = displacement(for: planet.orbit)
            delta = SCNVector3(
                hostDelta.x + localDelta.x,
                hostDelta.y + localDelta.y,
                hostDelta.z + localDelta.z
            )
        } else {
            return nil
        }
        let dx = delta.x
        let dy = delta.y
        let dz = delta.z
        return sqrt(dx * dx + dy * dy + dz * dz) / CGFloat(interval)
    }

    static var markerUnlockedColor: Any {
        sceneColor(white: 1)
    }

    static var markerLockedColor: Any {
        sceneColor(red: 1, green: 0.08, blue: 0.06)
    }

    static let satelliteMoons: [PlanetMoon] = [
        // Earth
        PlanetMoon(parentName: "Earth", name: "Moon", radius: au(1_737.4), orbitRadius: au(384_400), orbitDuration: days(27.321661), rotationDuration: days(27.321661), orbitTilt: SCNVector3(degrees(5.145), 0, degrees(-1.5)), axialTilt: degrees(6.68)),

        // Mars
        PlanetMoon(parentName: "Mars", name: "Phobos", radius: au(11.2667), orbitRadius: au(9_376), orbitDuration: days(0.31891), rotationDuration: days(0.31891), orbitTilt: SCNVector3(degrees(1.1), degrees(3), degrees(-2)), axialTilt: 0),
        PlanetMoon(parentName: "Mars", name: "Deimos", radius: au(6.2), orbitRadius: au(23_463), orbitDuration: days(1.26244), rotationDuration: days(1.26244), orbitTilt: SCNVector3(degrees(1.8), degrees(-5), degrees(3)), axialTilt: 0),

        // Jupiter
        PlanetMoon(parentName: "Jupiter", name: "Metis", radius: au(21.5), orbitRadius: au(128_000), orbitDuration: days(0.29478), rotationDuration: days(0.29478), orbitTilt: SCNVector3(degrees(0.06), degrees(4), degrees(1)), axialTilt: 0),
        PlanetMoon(parentName: "Jupiter", name: "Adrastea", radius: au(8.2), orbitRadius: au(129_000), orbitDuration: days(0.29826), rotationDuration: days(0.29826), orbitTilt: SCNVector3(degrees(0.03), degrees(-4), degrees(2)), axialTilt: 0),
        PlanetMoon(parentName: "Jupiter", name: "Amalthea", radius: au(83.5), orbitRadius: au(181_400), orbitDuration: days(0.49818), rotationDuration: days(0.49818), orbitTilt: SCNVector3(degrees(0.37), degrees(3), degrees(-3)), axialTilt: 0),
        PlanetMoon(parentName: "Jupiter", name: "Thebe", radius: au(49.3), orbitRadius: au(221_900), orbitDuration: days(0.67454), rotationDuration: days(0.67454), orbitTilt: SCNVector3(degrees(1.08), degrees(-6), degrees(1)), axialTilt: 0),
        PlanetMoon(parentName: "Jupiter", name: "Io", radius: au(1_821.6), orbitRadius: au(421_700), orbitDuration: days(1.76914), rotationDuration: days(1.76914), orbitTilt: SCNVector3(degrees(0.04), degrees(2), degrees(-1)), axialTilt: 0),
        PlanetMoon(parentName: "Jupiter", name: "Europa", radius: au(1_560.8), orbitRadius: au(671_100), orbitDuration: days(3.55118), rotationDuration: days(3.55118), orbitTilt: SCNVector3(degrees(0.47), degrees(-3), degrees(2)), axialTilt: 0),
        PlanetMoon(parentName: "Jupiter", name: "Ganymede", radius: au(2_634.1), orbitRadius: au(1_070_400), orbitDuration: days(7.15455), rotationDuration: days(7.15455), orbitTilt: SCNVector3(degrees(0.20), degrees(5), degrees(-4)), axialTilt: 0),
        PlanetMoon(parentName: "Jupiter", name: "Callisto", radius: au(2_410.3), orbitRadius: au(1_882_700), orbitDuration: days(16.68902), rotationDuration: days(16.68902), orbitTilt: SCNVector3(degrees(0.28), degrees(-6), degrees(3)), axialTilt: 0),
        PlanetMoon(parentName: "Jupiter", name: "Himalia", radius: au(85.0), orbitRadius: au(11_460_000), orbitDuration: days(250.56), rotationDuration: days(0.4), orbitTilt: SCNVector3(degrees(27.5), degrees(3), degrees(-6)), axialTilt: 0),
        PlanetMoon(parentName: "Jupiter", name: "Elara", radius: au(43.0), orbitRadius: au(11_740_000), orbitDuration: days(259.64), rotationDuration: days(0.5), orbitTilt: SCNVector3(degrees(28.2), degrees(-5), degrees(4)), axialTilt: 0),

        // Saturn
        PlanetMoon(parentName: "Saturn", name: "Mimas", radius: au(198.2), orbitRadius: au(185_539), orbitDuration: days(0.94242), rotationDuration: days(0.94242), orbitTilt: SCNVector3(degrees(1.57), degrees(4), degrees(-2)), axialTilt: 0),
        PlanetMoon(parentName: "Saturn", name: "Enceladus", radius: au(252.1), orbitRadius: au(238_042), orbitDuration: days(1.37022), rotationDuration: days(1.37022), orbitTilt: SCNVector3(degrees(0.01), degrees(-3), degrees(3)), axialTilt: 0),
        PlanetMoon(parentName: "Saturn", name: "Tethys", radius: au(531.1), orbitRadius: au(294_672), orbitDuration: days(1.88780), rotationDuration: days(1.88780), orbitTilt: SCNVector3(degrees(1.09), degrees(5), degrees(-4)), axialTilt: 0),
        PlanetMoon(parentName: "Saturn", name: "Dione", radius: au(561.4), orbitRadius: au(377_415), orbitDuration: days(2.73692), rotationDuration: days(2.73692), orbitTilt: SCNVector3(degrees(0.02), degrees(-5), degrees(2)), axialTilt: 0),
        PlanetMoon(parentName: "Saturn", name: "Rhea", radius: au(763.8), orbitRadius: au(527_068), orbitDuration: days(4.51821), rotationDuration: days(4.51821), orbitTilt: SCNVector3(degrees(0.35), degrees(3), degrees(-5)), axialTilt: 0),
        PlanetMoon(parentName: "Saturn", name: "Titan", radius: au(2_574.7), orbitRadius: au(1_221_870), orbitDuration: days(15.94542), rotationDuration: days(15.94542), orbitTilt: SCNVector3(degrees(0.33), degrees(-4), degrees(4)), axialTilt: 0),
        PlanetMoon(parentName: "Saturn", name: "Hyperion", radius: au(135.0), orbitRadius: au(1_481_100), orbitDuration: days(21.27661), rotationDuration: days(13.0), orbitTilt: SCNVector3(degrees(0.43), degrees(6), degrees(-2)), axialTilt: degrees(5)),
        PlanetMoon(parentName: "Saturn", name: "Iapetus", radius: au(734.5), orbitRadius: au(3_560_820), orbitDuration: days(79.3215), rotationDuration: days(79.3215), orbitTilt: SCNVector3(degrees(15.47), degrees(-8), degrees(6)), axialTilt: 0),
        PlanetMoon(parentName: "Saturn", name: "Phoebe", radius: au(106.5), orbitRadius: au(12_947_780), orbitDuration: days(550.48), rotationDuration: days(0.386), orbitTilt: SCNVector3(degrees(175.3), degrees(9), degrees(-7)), axialTilt: degrees(152)),
        PlanetMoon(parentName: "Saturn", name: "Janus", radius: au(89.5), orbitRadius: au(151_460), orbitDuration: days(0.69466), rotationDuration: days(0.69466), orbitTilt: SCNVector3(degrees(0.16), degrees(4), degrees(-2)), axialTilt: 0),

        // Uranus
        PlanetMoon(parentName: "Uranus", name: "Cressida", radius: au(41.0), orbitRadius: au(61_767), orbitDuration: days(0.46357), rotationDuration: -days(0.46357), orbitTilt: SCNVector3(degrees(0.01), degrees(2), degrees(-1)), axialTilt: 0),
        PlanetMoon(parentName: "Uranus", name: "Desdemona", radius: au(35.0), orbitRadius: au(62_658), orbitDuration: days(0.47365), rotationDuration: -days(0.47365), orbitTilt: SCNVector3(degrees(0.11), degrees(-2), degrees(1)), axialTilt: 0),
        PlanetMoon(parentName: "Uranus", name: "Juliet", radius: au(46.8), orbitRadius: au(64_358), orbitDuration: days(0.49307), rotationDuration: -days(0.49307), orbitTilt: SCNVector3(degrees(0.07), degrees(3), degrees(-2)), axialTilt: 0),
        PlanetMoon(parentName: "Uranus", name: "Portia", radius: au(67.6), orbitRadius: au(66_097), orbitDuration: days(0.51320), rotationDuration: -days(0.51320), orbitTilt: SCNVector3(degrees(0.06), degrees(-3), degrees(2)), axialTilt: 0),
        PlanetMoon(parentName: "Uranus", name: "Puck", radius: au(81.0), orbitRadius: au(86_004), orbitDuration: days(0.76183), rotationDuration: -days(0.76183), orbitTilt: SCNVector3(degrees(0.32), degrees(4), degrees(-2)), axialTilt: 0),
        PlanetMoon(parentName: "Uranus", name: "Miranda", radius: au(235.8), orbitRadius: au(129_900), orbitDuration: days(1.41348), rotationDuration: -days(1.41348), orbitTilt: SCNVector3(degrees(4.34), degrees(5), degrees(-2)), axialTilt: 0),
        PlanetMoon(parentName: "Uranus", name: "Ariel", radius: au(578.9), orbitRadius: au(190_900), orbitDuration: days(2.52038), rotationDuration: -days(2.52038), orbitTilt: SCNVector3(degrees(0.04), degrees(-4), degrees(3)), axialTilt: 0),
        PlanetMoon(parentName: "Uranus", name: "Umbriel", radius: au(584.7), orbitRadius: au(266_000), orbitDuration: days(4.14418), rotationDuration: -days(4.14418), orbitTilt: SCNVector3(degrees(0.13), degrees(3), degrees(-5)), axialTilt: 0),
        PlanetMoon(parentName: "Uranus", name: "Titania", radius: au(788.9), orbitRadius: au(436_300), orbitDuration: days(8.70587), rotationDuration: -days(8.70587), orbitTilt: SCNVector3(degrees(0.08), degrees(-6), degrees(2)), axialTilt: 0),
        PlanetMoon(parentName: "Uranus", name: "Oberon", radius: au(761.4), orbitRadius: au(583_500), orbitDuration: days(13.46323), rotationDuration: -days(13.46323), orbitTilt: SCNVector3(degrees(0.07), degrees(6), degrees(-4)), axialTilt: 0),

        // Neptune
        PlanetMoon(parentName: "Neptune", name: "Naiad", radius: au(33.0), orbitRadius: au(48_227), orbitDuration: days(0.29440), rotationDuration: days(0.29440), orbitTilt: SCNVector3(degrees(4.75), degrees(3), degrees(-2)), axialTilt: 0),
        PlanetMoon(parentName: "Neptune", name: "Thalassa", radius: au(41.0), orbitRadius: au(50_074), orbitDuration: days(0.31148), rotationDuration: days(0.31148), orbitTilt: SCNVector3(degrees(0.21), degrees(-3), degrees(2)), axialTilt: 0),
        PlanetMoon(parentName: "Neptune", name: "Despina", radius: au(75.0), orbitRadius: au(52_526), orbitDuration: days(0.33466), rotationDuration: days(0.33466), orbitTilt: SCNVector3(degrees(0.07), degrees(4), degrees(-3)), axialTilt: 0),
        PlanetMoon(parentName: "Neptune", name: "Galatea", radius: au(88.0), orbitRadius: au(61_953), orbitDuration: days(0.42875), rotationDuration: days(0.42875), orbitTilt: SCNVector3(degrees(0.05), degrees(-5), degrees(4)), axialTilt: 0),
        PlanetMoon(parentName: "Neptune", name: "Larissa", radius: au(97.0), orbitRadius: au(73_548), orbitDuration: days(0.55465), rotationDuration: days(0.55465), orbitTilt: SCNVector3(degrees(0.20), degrees(5), degrees(-4)), axialTilt: 0),
        PlanetMoon(parentName: "Neptune", name: "Hippocamp", radius: au(17.4), orbitRadius: au(105_283), orbitDuration: days(0.93620), rotationDuration: days(0.93620), orbitTilt: SCNVector3(degrees(0.06), degrees(-4), degrees(1)), axialTilt: 0),
        PlanetMoon(parentName: "Neptune", name: "Proteus", radius: au(210.0), orbitRadius: au(117_647), orbitDuration: days(1.12231), rotationDuration: days(1.12231), orbitTilt: SCNVector3(degrees(0.08), degrees(6), degrees(-3)), axialTilt: 0),
        PlanetMoon(parentName: "Neptune", name: "Triton", radius: au(1_353.4), orbitRadius: au(354_759), orbitDuration: days(5.87685), rotationDuration: -days(5.87685), orbitTilt: SCNVector3(degrees(156.9), degrees(-7), degrees(5)), axialTilt: degrees(157)),
        PlanetMoon(parentName: "Neptune", name: "Nereid", radius: au(170.0), orbitRadius: au(5_513_400), orbitDuration: days(360.13), rotationDuration: days(0.48), orbitTilt: SCNVector3(degrees(7.23), degrees(8), degrees(-6)), axialTilt: 0),
        PlanetMoon(parentName: "Neptune", name: "Halimede", radius: au(31.0), orbitRadius: au(16_611_000), orbitDuration: days(1_879.08), rotationDuration: -days(0.5), orbitTilt: SCNVector3(degrees(134.1), degrees(-8), degrees(6)), axialTilt: 0)
    ]

    static func makeCameraNode() -> SCNNode {
        // The reset flow and initial scene setup both use this same camera
        // builder so the starting viewpoint is always identical.
        let cameraNode = SCNNode()
        cameraNode.camera = SCNCamera()
        cameraNode.camera?.fieldOfView = 70
        cameraNode.camera?.zNear = defaultCameraNearPlane
        cameraNode.camera?.zFar = maximumCataloguedSystemRenderDistance
        cameraNode.position = cameraSpawnPosition
        return cameraNode
    }

    static func earthFacingCameraAngles(
        in scene: SCNScene,
        from cameraPosition: SCNVector3
    ) -> SCNVector3? {
        guard let earth = scene.rootNode.childNode(
            withName: "Earth",
            recursively: true
        ) else { return nil }

        return cameraAngles(toward: earth.worldPosition, from: cameraPosition)
    }

    static func spawnFacingCameraAngles(
        in scene: SCNScene,
        starSystem: StarSystem,
        from cameraPosition: SCNVector3
    ) -> SCNVector3? {
        if starSystem == .solarSystem {
            return earthFacingCameraAngles(in: scene, from: cameraPosition)
        }
        guard
            let primaryName = cataloguedSystem(for: starSystem)?.stars.first?.name,
            let primary = scene.rootNode.childNode(withName: primaryName, recursively: true)
        else { return nil }
        return cameraAngles(toward: primary.worldPosition, from: cameraPosition)
    }

    private static func cameraAngles(
        toward targetPosition: SCNVector3,
        from cameraPosition: SCNVector3
    ) -> SCNVector3? {

        let offset = SCNVector3(
            targetPosition.x - cameraPosition.x,
            targetPosition.y - cameraPosition.y,
            targetPosition.z - cameraPosition.z
        )
        let length = sqrt(
            offset.x * offset.x +
                offset.y * offset.y +
                offset.z * offset.z
        )
        guard length > 0 else { return nil }

        let direction = SCNVector3(
            offset.x / length,
            offset.y / length,
            offset.z / length
        )
        let pitch = asin(min(max(direction.y, -1), 1))
        let yaw = atan2(-direction.x, -direction.z)
        return SCNVector3(pitch, yaw, 0)
    }

    static func applyTimeAcceleration(_ factor: CGFloat, to scene: SCNScene?) {
        // Time acceleration is applied before SwiftUI passes elapsed simulation
        // time into applySimulationTime(_:to:). This function remains as the
        // platform bridge hook, but manual orbit placement avoids tiny
        // SCNAction deltas being visually skipped at low time speeds.
        _ = min(max(factor, 1), 1_000_000_000)
    }

    static func applySimulationTime(
        _ elapsedSeconds: TimeInterval,
        simulationDate: Date,
        simulationMode: SimulationMode = .regular,
        to scene: SCNScene?
    ) {
        guard let scene else { return }
        if let system = cataloguedSystems.first(where: {
            scene.rootNode.childNode(withName: $0.rootName, recursively: true) != nil
        }) {
            applyCataloguedSystemTime(
                elapsedSeconds,
                simulationDate: simulationDate,
                system: system,
                to: scene
            )
            return
        }
        // Mission replay is an additive layer over the complete Solar System.
        // Keep the same calculated orbit guides and supporting ephemeris data
        // available in every Solar System mode.
        SolarSystemEphemerisStore.shared.refreshIfNeeded()
        updateEphemerisOrbitRings(
            in: scene,
            simulationMode: simulationMode,
            simulationDate: simulationDate
        )
        hideLegacySolarSystemOrbitRings(in: scene)

        if let sun = scene.rootNode.childNode(withName: "Sun", recursively: true) {
            sun.eulerAngles.y = angle(for: elapsedSeconds, duration: sunRotationDuration)
        }

        for definition in beltDefinitions {
            let rotation = beltRotationAngle(for: definition, elapsedSeconds: elapsedSeconds)
            scene.rootNode
                .childNode(withName: "\(definition.id) Rotation Root", recursively: true)?
                .eulerAngles.y = rotation
        }

        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0
        SCNTransaction.disableActions = true

        for planet in Planet.modelPlanets {
            let orbitPlaneNode = scene.rootNode
                .childNode(withName: "\(planet.name) Tilted Orbit Plane", recursively: true)
            let orbitSpinnerNode = scene.rootNode
                .childNode(withName: "\(planet.name) Orbit Spinner", recursively: true)

            // Replays and live mode intentionally share the same DE442 solar
            // system timeline. Mission packs add only the spacecraft path.
            let ephemerisPosition = SolarSystemEphemerisStore.shared.scenePosition(
                for: planet.name,
                date: simulationDate
            )
            if let ephemerisPosition {
                orbitPlaneNode?.eulerAngles = SCNVector3Zero
                orbitSpinnerNode?.eulerAngles = SCNVector3Zero
                if let planetNode = scene.rootNode.childNode(withName: planet.name, recursively: true) {
                    planetNode.position = ephemerisPosition
                    planetNode.opacity = 1
                }
            }

            if let planetNode = scene.rootNode.childNode(withName: planet.name, recursively: true) {
                planetNode.eulerAngles = SCNVector3(0, angle(for: elapsedSeconds, duration: planet.rotationDuration), planet.axialTilt)
            }
        }

        for moon in satelliteMoons {
            let parentPosition = SolarSystemEphemerisStore.shared.scenePosition(
                for: moon.parentName,
                date: simulationDate
            )
            guard
                let parentPosition,
                let moonOrbitAnchor = scene.rootNode.childNode(withName: moon.ephemerisOrbitAnchorName, recursively: true)
            else { continue }

            moonOrbitAnchor.position = parentPosition
        }

        for moon in satelliteMoons {
            let orbitSpinnerNode = scene.rootNode
                .childNode(withName: moon.orbitSpinnerName, recursively: true)

            let regularEphemerisPosition = SolarSystemEphemerisStore.shared.scenePosition(
                for: moon.name,
                date: simulationDate,
                relativeTo: moon.parentName
            )
            let moonPosition = regularEphemerisPosition
            if let moonPosition,
               scene.rootNode.childNode(withName: moon.name, recursively: true) != nil {
                scene.rootNode
                    .childNode(withName: "\(moon.name) Tilted Orbit Plane", recursively: true)?
                    .eulerAngles = SCNVector3Zero
                orbitSpinnerNode?.eulerAngles = SCNVector3Zero
                if let moonNode = scene.rootNode.childNode(withName: moon.name, recursively: true) {
                    moonNode.position = moonPosition
                    moonNode.opacity = 1
                }
            } else if let moonNode = scene.rootNode.childNode(withName: moon.name, recursively: true) {
                moonNode.opacity = 0
            }

            if let moonNode = scene.rootNode.childNode(withName: moon.name, recursively: true) {
                moonNode.eulerAngles = SCNVector3(0, angle(for: elapsedSeconds, duration: moon.rotationDuration), moon.axialTilt)
            }
        }

        if let replayStore = simulationMode.replayStore,
           let spacecraftName = simulationMode.spacecraftName,
           let spacecraftPosition = replayStore.scenePosition(
               for: spacecraftName,
               date: simulationDate
           ),
           let spacecraft = scene.rootNode.childNode(
               withName: spacecraftName,
               recursively: true
           ) {
            spacecraft.position = spacecraftPosition
            spacecraft.opacity = 1
            let completedSegments = replayStore.completedSegmentCount(at: simulationDate)
            scene.rootNode
                .childNode(withName: "\(spacecraftName) Trail", recursively: true)?
                .geometry?
                .elements
                .first?
                .primitiveRange = NSRange(location: 0, length: completedSegments)
            let tipPositions = replayStore.trailTipPositionsRelativeToSpacecraft(
                at: simulationDate
            )
            if tipPositions.count >= 2 {
                scene.rootNode
                    .childNode(withName: "\(spacecraftName) Trail Tip", recursively: true)?
                    .geometry = trajectoryGeometry(
                        positions: tipPositions,
                        color: sceneColor(
                            red: simulationMode.trailColor.red,
                            green: simulationMode.trailColor.green,
                            blue: simulationMode.trailColor.blue,
                            alpha: 0.92
                        )
                    )
            }
        }

        SCNTransaction.commit()
    }

    private static func applyCataloguedSystemTime(
        _ elapsedSeconds: TimeInterval,
        simulationDate: Date,
        system: CataloguedSystem,
        to scene: SCNScene
    ) {
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0
        SCNTransaction.disableActions = true

        guard let systemRoot = scene.rootNode.childNode(
            withName: system.rootName,
            recursively: true
        ) else {
            SCNTransaction.commit()
            return
        }
        let origin = cataloguedRenderOrigin(for: system.starSystem, in: scene)
        let originOffset = SCNVector3(
            CGFloat(-origin.x),
            CGFloat(-origin.y),
            CGFloat(-origin.z)
        )

        for star in system.stars {
            guard
                let anchor = scene.rootNode.childNode(
                    withName: cataloguedStarAnchorName(star.name),
                    recursively: true
                ),
                let visualNode = scene.rootNode.childNode(
                    withName: star.name,
                    recursively: true
                )
            else { continue }
            anchor.position = star.orbit?.position(
                at: simulationDate,
                relativeTo: origin
            ) ?? originOffset
            systemRoot.childNode(
                withName: "\(star.name) Orbit Ring",
                recursively: false
            )?.position = originOffset
            if let duration = star.rotationDuration {
                visualNode.eulerAngles.y = angle(for: elapsedSeconds, duration: duration)
            }
        }

        for planet in system.planets {
            guard let node = scene.rootNode.childNode(
                withName: planet.name,
                recursively: true
            ) else { continue }
            node.position = planet.orbit.position(at: simulationDate)
            if let duration = planet.rotationDuration {
                node.eulerAngles.y = angle(for: elapsedSeconds, duration: duration)
            }
        }

        for belt in system.belts {
            let planeRoot = scene.rootNode.childNode(
                withName: "\(belt.id) Orbital Plane",
                recursively: true
            )
            let beltRoot = scene.rootNode.childNode(
                withName: "\(belt.id) Rotation Root",
                recursively: true
            )
            // Translate the plane as a whole. Applying the floating-origin
            // offset to its rotating child would rotate that translation and
            // make the belt orbit the system centre after a rebase.
            planeRoot?.position = originOffset
            beltRoot?.position = SCNVector3Zero
            beltRoot?.eulerAngles.y = beltRotationAngle(for: belt, elapsedSeconds: elapsedSeconds)
        }

        SCNTransaction.commit()
    }

    private static func updateEphemerisOrbitRings(
        in scene: SCNScene,
        simulationMode: SimulationMode,
        simulationDate: Date
    ) {
        guard let solarSystem = scene.rootNode.childNode(withName: "Centered Solar System Model", recursively: true) else { return }
        var refreshedExistingTrajectory = false
        let canRefreshExistingTrajectory = Date().timeIntervalSince(
            lastExistingDE442TrajectoryRefreshWallTime
        ) >= 0.25
        for planet in Planet.modelPlanets {
            let trajectoryName = "\(planet.name) Ephemeris Trajectory"
            let existing = solarSystem.childNode(withName: trajectoryName, recursively: false)
            let needsRefresh = shouldRefreshDE442Trajectory(
                node: existing,
                simulationDate: simulationDate,
                orbitalPeriod: planet.orbitDuration
            )
            if needsRefresh && (
                existing == nil ||
                    (!refreshedExistingTrajectory && canRefreshExistingTrajectory)
            ) {
                if existing != nil {
                    refreshedExistingTrajectory = true
                    lastExistingDE442TrajectoryRefreshWallTime = Date()
                }
                let positions = SolarSystemEphemerisStore.shared.trajectoryRingPositions(
                    for: planet.name,
                    date: simulationDate,
                    orbitalPeriod: planet.orbitDuration,
                    sampleCount: 1_024
                )
                if positions.count >= 3 {
                    upsertTrajectoryNode(
                        named: trajectoryName,
                        positions: positions,
                        color: planet.orbitColor,
                        initialOpacity: 1,
                        in: solarSystem
                    )
                    if let trajectory = solarSystem.childNode(
                        withName: trajectoryName,
                        recursively: false
                    ) {
                        trajectory.simdTransform = matrix_identity_float4x4
                        recordDE442TrajectoryRefresh(
                            on: trajectory,
                            simulationDate: simulationDate
                        )
                    }
                } else if let transform = SolarSystemEphemerisStore.shared.orbitRingTransform(
                    for: planet.name,
                    date: simulationDate
                ) {
                    upsertTrajectoryNode(
                        named: trajectoryName,
                        positions: canonicalOrbitRingPositions(sampleCount: 1_024),
                        color: planet.orbitColor,
                        initialOpacity: 1,
                        in: solarSystem
                    )
                    solarSystem.childNode(
                        withName: trajectoryName,
                        recursively: false
                    )?.simdTransform = transform
                }
            }

            hideLegacyPlanetOrbitRing(named: planet.name, in: scene)
        }

        for moon in satelliteMoons {
            let moonTrajectoryName = moon.ephemerisTrajectoryName
            let moonOrbitAnchor: SCNNode
            if let existingAnchor = solarSystem.childNode(withName: moon.ephemerisOrbitAnchorName, recursively: false) {
                moonOrbitAnchor = existingAnchor
            } else {
                let anchor = SCNNode()
                anchor.name = moon.ephemerisOrbitAnchorName
                solarSystem.addChildNode(anchor)
                moonOrbitAnchor = anchor
            }

            let existingTrajectory = moonOrbitAnchor.childNode(
                withName: moonTrajectoryName,
                recursively: false
            )
            if existingTrajectory == nil {
                upsertTrajectoryNode(
                    named: moonTrajectoryName,
                    positions: canonicalOrbitRingPositions(sampleCount: 512),
                    color: sceneColor(white: 0.72, alpha: 0.75),
                    initialOpacity: 0,
                    in: moonOrbitAnchor
                )
            }
            if moon.name == "Moon" {
                let needsRefresh = shouldRefreshDE442Trajectory(
                    node: existingTrajectory,
                    simulationDate: simulationDate,
                    orbitalPeriod: moon.orbitDuration
                )
                if needsRefresh && (
                    existingTrajectory == nil ||
                        (!refreshedExistingTrajectory && canRefreshExistingTrajectory)
                ) {
                    if existingTrajectory != nil {
                        refreshedExistingTrajectory = true
                        lastExistingDE442TrajectoryRefreshWallTime = Date()
                    }
                    let positions = SolarSystemEphemerisStore.shared.trajectoryRingPositions(
                        for: moon.name,
                        date: simulationDate,
                        orbitalPeriod: abs(moon.orbitDuration),
                        sampleCount: 512,
                        relativeTo: moon.parentName
                    )
                    if positions.count >= 3 {
                        upsertTrajectoryNode(
                            named: moonTrajectoryName,
                            positions: positions,
                            color: sceneColor(white: 0.72, alpha: 0.75),
                            initialOpacity: 0,
                            in: moonOrbitAnchor
                        )
                        if let trajectory = moonOrbitAnchor.childNode(
                            withName: moonTrajectoryName,
                            recursively: false
                        ) {
                            trajectory.simdTransform = matrix_identity_float4x4
                            recordDE442TrajectoryRefresh(
                                on: trajectory,
                                simulationDate: simulationDate
                            )
                        }
                    }
                }
            } else if let transform = SolarSystemEphemerisStore.shared.orbitRingTransform(
                for: moon.name,
                date: simulationDate
            ) {
                moonOrbitAnchor.childNode(
                    withName: moonTrajectoryName,
                    recursively: false
                )?.simdTransform = transform
            }
        }
    }

    private final class TrajectoryNode: SCNNode {
        var de442TrajectoryEpoch: TimeInterval?
        var de442TrajectoryWallTime: TimeInterval?
        var usesDE442Trajectory = false

        override init() {
            super.init()
        }

        required init?(coder: NSCoder) {
            super.init(coder: coder)
        }
    }

    private static var lastExistingDE442TrajectoryRefreshWallTime = Date.distantPast

    private static func shouldRefreshDE442Trajectory(
        node: SCNNode?,
        simulationDate: Date,
        orbitalPeriod: TimeInterval
    ) -> Bool {
        guard let node = node as? TrajectoryNode,
              let epoch = node.de442TrajectoryEpoch,
              let wallTime = node.de442TrajectoryWallTime
        else { return true }
        let simulationDelta = abs(simulationDate.timeIntervalSince1970 - epoch)
        // The cached guide already spans half an orbit into the past and
        // future, so it remains the exact DE442 trajectory while the body
        // travels through that window. A quarter-period refresh keeps broad
        // overlap, while the wall-time gate distributes extreme-warp refreshes
        // across frames instead of rebuilding every ring in one pulse.
        let minimumSimulationDelta = max(abs(orbitalPeriod) / 4, 60)
        let minimumWallDelta: TimeInterval = 1
        return simulationDelta >= minimumSimulationDelta &&
            Date().timeIntervalSince1970 - wallTime >= minimumWallDelta
    }

    private static func recordDE442TrajectoryRefresh(
        on node: SCNNode,
        simulationDate: Date
    ) {
        guard let node = node as? TrajectoryNode else { return }
        node.de442TrajectoryEpoch = simulationDate.timeIntervalSince1970
        node.de442TrajectoryWallTime = Date().timeIntervalSince1970
        node.usesDE442Trajectory = true
    }

    private static func canonicalOrbitRingPositions(sampleCount: Int) -> [SCNVector3] {
        guard sampleCount >= 3 else { return [] }
        return (0...sampleCount).map { index in
            let angle = Double(index) / Double(sampleCount) * .pi * 2
            return SCNVector3(cos(angle), sin(angle), 0)
        }
    }

    private static func upsertTrajectoryNode(
        named name: String,
        positions: [SCNVector3],
        color: Any,
        initialOpacity: CGFloat,
        in parentNode: SCNNode
    ) {
        if let trajectoryNode = parentNode.childNode(withName: name, recursively: false) {
            trajectoryNode.geometry = trajectoryGeometry(positions: positions, color: color)
        } else {
            let trajectoryNode = TrajectoryNode()
            trajectoryNode.geometry = trajectoryGeometry(positions: positions, color: color)
            trajectoryNode.name = name
            trajectoryNode.renderingOrder = -5
            trajectoryNode.opacity = initialOpacity
            parentNode.addChildNode(trajectoryNode)
        }
    }

    private static func hideLegacySolarSystemOrbitRings(in scene: SCNScene) {
        for planet in Planet.modelPlanets {
            hideLegacyPlanetOrbitRing(named: planet.name, in: scene)
        }

        scene.rootNode
            .childNode(withName: "Moon Orbit Ring", recursively: true)?
            .opacity = 0
    }

    private static func hideLegacyPlanetOrbitRing(named planetName: String, in scene: SCNScene) {
        scene.rootNode
            .childNode(withName: "\(planetName) Tilted Orbit Plane", recursively: true)?
            .childNode(withName: "Orbit Ring", recursively: false)?
            .opacity = 0
    }

    static func moveSkySphere(in scene: SCNScene?, to position: SCNVector3) {
        // The skybox is a huge textured sphere that follows the camera. Since
        // the camera remains at the sphere's center, every star stays visible
        // and the user can never reach the edge of the skybox.
        scene?
            .rootNode
            .childNode(withName: skySphereNodeName, recursively: true)?
            .position = position
    }

    static func makeScene(
        for starSystem: StarSystem,
        simulationMode: SimulationMode = .regular
    ) -> SCNScene {
        // This is the root of the whole 3D world: background color, lighting,
        // enclosing spherical skybox, and one independently selectable system.
        let scene = SCNScene()
        scene.rootNode.name = "Scene for \(starSystem.rawValue)"
        scene.background.contents = backgroundColor

        // A low ambient light keeps the shaded side of planets readable while
        // still letting the Sun's point light sell the model's center.
        let lightNode = SCNNode()
        lightNode.light = SCNLight()
        lightNode.light?.type = .ambient
        lightNode.light?.intensity = 120
        scene.rootNode.addChildNode(lightNode)

        addSkySphere(to: scene)
        if starSystem == .solarSystem {
            addSolarSystem(to: scene, simulationMode: simulationMode)
        } else {
            addCataloguedStarSystem(starSystem, to: scene)
        }
        return scene
    }

    private static func addSkySphere(to scene: SCNScene) {
        // The skybox is actual inward-visible geometry instead of only
        // scene.background. It stays fixed around the model while the camera
        // moves inside it, which makes the boundaries and scale easier to read.
        let sphere = SCNSphere(radius: skyboxRadius)
        sphere.segmentCount = 96

        let material = SCNMaterial()
        // NASA SVS Deep Star Maps 2020 is an ICRF/J2000 plate-carree map made
        // from Gaia DR2, Hipparcos, and Tycho catalog data. It replaces the
        // old random star generator while preserving that generator as a safe
        // fallback if the bundled asset is ever omitted from a build.
        material.diffuse.contents = bundledNASASkyTexture()
            ?? skyTexture(size: 2048, stars: 8500)
        material.emission.contents = material.diffuse.contents
        material.lightingModel = .constant
        material.isDoubleSided = true
        material.writesToDepthBuffer = false
        material.diffuse.wrapS = .repeat
        material.diffuse.wrapT = .clamp
        material.diffuse.minificationFilter = .linear
        material.diffuse.magnificationFilter = .linear
        material.diffuse.mipFilter = .linear
        material.diffuse.maxAnisotropy = 16
        sphere.firstMaterial = material

        let node = SCNNode(geometry: sphere)
        node.name = skySphereNodeName
        node.renderingOrder = -1000
        scene.rootNode.addChildNode(node)
    }

    private static func addSolarSystem(
        to scene: SCNScene,
        simulationMode: SimulationMode
    ) {
        // All model content lives under one parent node at the origin. This
        // makes it clear that the solar system is the center of the skybox and
        // avoids leaving random free-floating stars inside the navigable area.
        let solarSystem = SCNNode()
        solarSystem.name = "Centered Solar System Model"

        addSun(to: solarSystem)
        Planet.modelPlanets.forEach { planet in
            addPlanet(planet, to: solarSystem)
        }
        // Mission replay adds a spacecraft and trail to the same complete
        // Solar System scene; belts and their streaming detail remain active.
        addMinorBodyBelts(to: solarSystem)
        if simulationMode.replayStore != nil {
            addMissionReplay(simulationMode, to: solarSystem)
        }

        scene.rootNode.addChildNode(solarSystem)
    }

    private static func addMissionReplay(
        _ simulationMode: SimulationMode,
        to solarSystem: SCNNode
    ) {
        guard
            let store = simulationMode.replayStore,
            let spacecraftName = simulationMode.spacecraftName
        else { return }
        let spacecraftRadius = missionSpacecraftRenderedRadius(for: simulationMode)

        let probe = SCNNode()
        probe.name = spacecraftName
        probe.opacity = 0
        if let model = missionSpacecraftModelNode(for: simulationMode) {
            probe.addChildNode(model)
        } else {
            // Keep mission playback usable if a model is accidentally omitted
            // from a build. The regression suite verifies that release builds
            // resolve all four official NASA assets instead of using this.
            let geometry = SCNSphere(radius: spacecraftRadius)
            geometry.segmentCount = 32
            geometry.firstMaterial = material(
                diffuse: sceneColor(red: 0.86, green: 0.90, blue: 0.96),
                emission: sceneColor(
                    red: simulationMode.trailColor.red * 0.45,
                    green: simulationMode.trailColor.green * 0.45,
                    blue: simulationMode.trailColor.blue * 0.45
                )
            )
            let fallback = SCNNode(geometry: geometry)
            fallback.name = "\(spacecraftName) Model Fallback"
            probe.addChildNode(fallback)
        }
        solarSystem.addChildNode(probe)
        addDistanceMarker(
            named: spacecraftName,
            radius: spacecraftRadius,
            to: probe,
            authoredTextWorldHeight: spacecraftRadius * 0.5
        )

        let positions = store.trajectoryPositions()
        guard positions.count >= 2 else { return }
        let trailGeometry = trajectoryGeometry(
            positions: positions,
            color: sceneColor(
                red: simulationMode.trailColor.red,
                green: simulationMode.trailColor.green,
                blue: simulationMode.trailColor.blue,
                alpha: 0.92
            )
        )
        trailGeometry.elements.first?.primitiveRange = NSRange(location: 0, length: 0)
        let trail = SCNNode(geometry: trailGeometry)
        trail.name = "\(spacecraftName) Trail"
        trail.renderingOrder = -4
        solarSystem.addChildNode(trail)

        let trailTip = SCNNode()
        trailTip.name = "\(spacecraftName) Trail Tip"
        trailTip.renderingOrder = -4
        // Keep the live tip in the spacecraft's local coordinate frame. The
        // final vertex is zero, so metre-scale probes stay attached even when
        // their heliocentric position is tens or hundreds of AU.
        probe.addChildNode(trailTip)
    }

    static func missionSpacecraftModelNode(
        for simulationMode: SimulationMode,
        bundle: Bundle = .main
    ) -> SCNNode? {
        guard
            let resourceName = missionSpacecraftModelResourceNames[simulationMode],
            let modelURL = bundle.url(forResource: resourceName, withExtension: "usdz"),
            let modelScene = try? SCNScene(url: modelURL, options: nil)
        else { return nil }

        let importedRoot = modelScene.rootNode.clone()
        let bounds = importedRoot.boundingBox
        let width = bounds.max.x - bounds.min.x
        let height = bounds.max.y - bounds.min.y
        let depth = bounds.max.z - bounds.min.z
        let sourceRadius = sqrt(width * width + height * height + depth * depth) / 2
        guard sourceRadius.isFinite, sourceRadius > 0 else { return nil }

        // NASA's assets use different authoring units and origins. Normalize
        // their complete bounding sphere into the existing visible replay
        // radius so paths, labels, picking, and camera precision remain intact.
        let scale = missionSpacecraftRenderedRadius(for: simulationMode) / sourceRadius
        let center = SCNVector3(
            (bounds.min.x + bounds.max.x) / 2,
            (bounds.min.y + bounds.max.y) / 2,
            (bounds.min.z + bounds.max.z) / 2
        )
        importedRoot.scale = SCNVector3(scale, scale, scale)
        importedRoot.position = SCNVector3(
            -center.x * scale,
            -center.y * scale,
            -center.z * scale
        )
        importedRoot.name = "\(simulationMode.spacecraftName ?? resourceName) NASA Model"
        return importedRoot
    }

    private static func addMinorBodyBelts(to solarSystem: SCNNode) {
        addMinorBodyBelts(beltDefinitions, to: solarSystem)
    }

    private static func addMinorBodyBelts(
        _ definitions: [BeltDefinition],
        to solarSystem: SCNNode
    ) {
        // Each distant belt is one point-primitive geometry, so thousands of
        // apparent objects cost one scene node and one draw submission rather
        // than thousands of independently traversed SCNNodes.
        for definition in definitions {
            let planeRoot = SCNNode()
            planeRoot.name = "\(definition.id) Orbital Plane"
            planeRoot.simdTransform = beltPlaneTransform(
                inclination: definition.inclination,
                longitudeOfAscendingNode: definition.longitudeOfAscendingNode
            )
            let rotationRoot = SCNNode()
            rotationRoot.name = "\(definition.id) Rotation Root"
            let node = SCNNode(geometry: distantBeltGeometry(for: definition))
            node.name = "\(definition.id) Distant Point Cloud"
            node.renderingOrder = -10
            rotationRoot.addChildNode(node)
            planeRoot.addChildNode(rotationRoot)
            solarSystem.addChildNode(planeRoot)
        }
    }

    private static func beltPlaneTransform(
        inclination: CGFloat,
        longitudeOfAscendingNode: CGFloat
    ) -> simd_float4x4 {
        // Local X/Z span the belt and local Y is its normal. This basis is the
        // same Ω/i transformation used by CataloguedOrbit, including the
        // astronomical-Z to SceneKit-Y axis conversion.
        let node = Float(longitudeOfAscendingNode)
        let tilt = Float(inclination)
        let cosNode = cos(node)
        let sinNode = sin(node)
        let cosTilt = cos(tilt)
        let sinTilt = sin(tilt)
        return simd_float4x4(columns: (
            SIMD4(cosNode, 0, sinNode, 0),
            SIMD4(sinNode * sinTilt, cosTilt, -cosNode * sinTilt, 0),
            SIMD4(-sinNode * cosTilt, sinTilt, cosNode * cosTilt, 0),
            SIMD4(0, 0, 0, 1)
        ))
    }

    static func beltLocalPosition(
        for systemPosition: SCNVector3,
        definition: BeltDefinition
    ) -> SCNVector3 {
        let inversePlane = simd_inverse(beltPlaneTransform(
            inclination: definition.inclination,
            longitudeOfAscendingNode: definition.longitudeOfAscendingNode
        ))
        let local = inversePlane * SIMD4<Float>(
            Float(systemPosition.x),
            Float(systemPosition.y),
            Float(systemPosition.z),
            1
        )
        return SCNVector3(local.x, local.y, local.z)
    }

    static func updateDistantBeltAppearance(
        _ visible: Bool,
        definition: BeltDefinition,
        heliocentricCameraDistance: CGFloat,
        in scene: SCNScene
    ) {
        guard let node = scene.rootNode.childNode(
            withName: "\(definition.id) Distant Point Cloud",
            recursively: true
        ) else { return }

        guard visible, let element = node.geometry?.elements.first else {
            node.opacity = 0
            return
        }

        // SceneKit will not render point primitives below roughly one screen
        // point. Drawing every asteroid after the projected belt has become
        // small therefore makes the points overlap and falsely brighten it.
        // Keep the same deterministic, uniform point ordering, but draw a
        // fraction proportional to the belt's projected screen area (1/d²).
        let appearance = distantBeltAppearance(
            for: definition,
            cameraDistance: heliocentricCameraDistance
        )
        node.opacity = appearance.opacity
        element.primitiveRange = NSRange(
            location: 0,
            length: appearance.pointCount
        )
    }

    static func updateCataloguedBeltAppearance(
        for starSystem: StarSystem,
        cameraPosition: SCNVector3,
        in scene: SCNScene,
        hiddenBeltIDs: Set<String> = []
    ) {
        guard
            let system = cataloguedSystem(for: starSystem),
            !system.belts.isEmpty,
            let root = scene.rootNode.childNode(
                withName: system.rootName,
                recursively: true
            )
        else { return }
        // Use the logical barycentric camera coordinate rather than its
        // floating-origin render coordinate. This feeds the exact same 1/d²
        // point-count/opacity process used by Solar System belts even after a
        // catalog scene has rebased near a distant object.
        let origin = cataloguedRenderOrigin(for: starSystem, in: scene)
        let localCamera = root.presentation.convertPosition(cameraPosition, from: nil)
        let logicalCamera = origin + SIMD3(
            Double(localCamera.x),
            Double(localCamera.y),
            Double(localCamera.z)
        )
        let distance = CGFloat(simd_length(logicalCamera))
        for belt in system.belts {
            updateDistantBeltAppearance(
                !hiddenBeltIDs.contains(belt.id),
                definition: belt,
                heliocentricCameraDistance: distance,
                in: scene
            )
        }
    }

    static func distantBeltAppearance(
        for definition: BeltDefinition,
        cameraDistance: CGFloat
    ) -> (pointCount: Int, opacity: CGFloat) {
        let referenceDistance = max(definition.outerRadius, 0.000_001)
        let distance = max(cameraDistance, referenceDistance)
        let angularScale = referenceDistance / distance
        let projectedAreaFraction = angularScale * angularScale

        // Never collapse a distant belt to a few isolated points. Retain ten
        // percent of its deterministic sample so it still reads as a belt,
        // then lower the layer opacity to compensate for the extra fragments.
        let renderedFraction = max(projectedAreaFraction, 0.10)
        let pointCount = max(
            1,
            min(
                definition.distantPointCount,
                Int(ceil(CGFloat(definition.distantPointCount) * renderedFraction))
            )
        )
        let opacity = min(
            1,
            max(0.05, projectedAreaFraction / renderedFraction)
        )
        return (pointCount, opacity)
    }

    private static var distantBeltGeometryCache: [String: SCNGeometry] = [:]

    private static func distantBeltGeometry(for definition: BeltDefinition) -> SCNGeometry {
        if let cachedGeometry = distantBeltGeometryCache[definition.id] {
            return cachedGeometry
        }

        var random = DeterministicRandom(seed: definition.seed)
        var vertices: [SCNVector3] = []
        vertices.reserveCapacity(definition.distantPointCount)

        for _ in 0..<definition.distantPointCount {
            let angle = random.next(in: 0...(.pi * 2))
            // Square-root interpolation distributes points by annular area
            // instead of crowding them toward the inner edge.
            let innerSquared = definition.innerRadius * definition.innerRadius
            let outerSquared = definition.outerRadius * definition.outerRadius
            let radius = sqrt(
                innerSquared + random.nextUnit() * (outerSquared - innerSquared)
            )
            let verticalBias = random.next(in: -1...1)
            let y = verticalBias * abs(verticalBias) * definition.verticalHalfThickness
            vertices.append(SCNVector3(cos(angle) * radius, y, sin(angle) * radius))
        }

        let source = SCNGeometrySource(vertices: vertices)
        let indices = (0..<vertices.count).map(Int32.init)
        let element = SCNGeometryElement(indices: indices, primitiveType: .point)
        // Use the smallest practical screen-space point and adjust the number
        // drawn as the camera recedes; SceneKit clamps the minimum radius to
        // one screen point even when a smaller value is requested.
        element.pointSize = definition.representativeOrbitRadius * 0.001
        element.minimumPointScreenSpaceRadius = 1
        element.maximumPointScreenSpaceRadius = 1
        let geometry = SCNGeometry(sources: [source], elements: [element])

        let color = sceneColor(
            red: definition.color.red,
            green: definition.color.green,
            blue: definition.color.blue,
            alpha: 0.72
        )
        let material = SCNMaterial()
        material.diffuse.contents = color
        material.emission.contents = color
        material.lightingModel = .constant
        material.blendMode = .alpha
        material.writesToDepthBuffer = false
        geometry.firstMaterial = material

        distantBeltGeometryCache[definition.id] = geometry
        return geometry
    }

    static func makeDetailedAsteroidSector(
        for definition: BeltDefinition,
        sectorIndex: Int,
        highDetail: Bool
    ) -> SCNNode {
        // Only this temporary sector root and its visible nodes are retained.
        // All transforms are deterministically regenerated from the sector seed.
        let sectorRoot = SCNNode()
        sectorRoot.name = "\(definition.id) Detail Sector \(sectorIndex)"

        let mixedSeed = definition.seed
            ^ UInt64(truncatingIfNeeded: sectorIndex &* 0x45D9F3B)
            ^ 0xD1B54A32D192ED03
        var random = DeterministicRandom(seed: mixedSeed)
        let sectorWidth = CGFloat.pi * 2 / CGFloat(definition.sectorCount)
        let sectorStart = CGFloat(sectorIndex) * sectorWidth

        for _ in 0..<definition.detailedAsteroidsPerSector {
            let angle = sectorStart + random.nextUnit() * sectorWidth
            let innerSquared = definition.innerRadius * definition.innerRadius
            let outerSquared = definition.outerRadius * definition.outerRadius
            let radius = sqrt(
                innerSquared + random.nextUnit() * (outerSquared - innerSquared)
            )
            let y = random.next(in: -definition.verticalHalfThickness...definition.verticalHalfThickness)
            let renderedRadius = random.next(
                in: definition.minimumRenderedRadius...definition.maximumRenderedRadius
            )
            let shapeX = random.next(in: 0.65...1.45)
            let shapeY = random.next(in: 0.55...1.25)
            let shapeZ = random.next(in: 0.65...1.45)
            let materialVariant = Int(random.nextUInt64() % 3)

            let asteroidContainer = SCNNode()
            asteroidContainer.position = SCNVector3(
                cos(angle) * radius,
                y,
                sin(angle) * radius
            )
            asteroidContainer.scale = SCNVector3(
                renderedRadius,
                renderedRadius,
                renderedRadius
            )

            let asteroidBody = SCNNode(
                geometry: detailedAsteroidGeometry(
                    highDetail: highDetail,
                    materialVariant: materialVariant
                )
            )
            // Asteroids deliberately have no names, labels, registry entries,
            // physics bodies, or individual orbit actions.
            asteroidBody.scale = SCNVector3(shapeX, shapeY, shapeZ)
            asteroidBody.eulerAngles = SCNVector3(
                random.next(in: 0...(.pi * 2)),
                random.next(in: 0...(.pi * 2)),
                random.next(in: 0...(.pi * 2))
            )
            asteroidContainer.addChildNode(asteroidBody)

            let marker = makeAsteroidVisualMarker(
                verticalOffset: max(shapeX, shapeY, shapeZ) +
                    asteroidMarkerRadiusFraction * 2
            )
            asteroidContainer.addChildNode(marker)
            sectorRoot.addChildNode(asteroidContainer)
        }

        return sectorRoot
    }

    @discardableResult
    static func attachDetailedAsteroidSector(
        _ sectorRoot: SCNNode,
        for definition: BeltDefinition,
        to solarSystem: SCNNode
    ) -> Bool {
        guard let rotationRoot = solarSystem.childNode(
            withName: "\(definition.id) Rotation Root",
            recursively: true
        ) else { return false }

        rotationRoot.addChildNode(sectorRoot)
        return true
    }

    static func setDetailedAsteroidGeometry(in sectorRoot: SCNNode, highDetail: Bool) {
        for asteroidContainer in sectorRoot.childNodes {
            guard
                let asteroidBody = asteroidContainer.childNodes.first,
                let currentGeometry = asteroidBody.geometry
            else { continue }
            let materialVariant =
                lowDetailAsteroidGeometries.firstIndex(where: { $0 === currentGeometry }) ??
                highDetailAsteroidGeometries.firstIndex(where: { $0 === currentGeometry }) ??
                0
            asteroidBody.geometry = detailedAsteroidGeometry(
                highDetail: highDetail,
                materialVariant: materialVariant
            )
        }
    }

    static func detailedAsteroidReferences(
        in sectorRoot: SCNNode
    ) -> [DetailedAsteroidReference] {
        sectorRoot.childNodes.compactMap { asteroidContainer in
            guard asteroidContainer.childNodes.count >= 2 else { return nil }
            let body = asteroidContainer.childNodes[0]
            let marker = asteroidContainer.childNodes[1]
            let renderedRadius = asteroidContainer.scale.x
            let shapeRadius = max(body.scale.x, body.scale.y, body.scale.z)
            return DetailedAsteroidReference(
                body: asteroidContainer,
                marker: marker,
                renderedRadius: renderedRadius,
                radius: renderedRadius * shapeRadius
            )
        }
    }

    private static func makeAsteroidVisualMarker(verticalOffset: CGFloat) -> SCNNode {
        // The marker's authored radius is a tiny fraction of one asteroid
        // radius. Runtime distance compensation keeps it screen-stable.
        let geometry = SCNSphere(radius: asteroidMarkerRadiusFraction)
        geometry.segmentCount = 6
        let material = SCNMaterial()
        material.diffuse.contents = sceneColor(white: 1)
        material.emission.contents = sceneColor(white: 1)
        material.lightingModel = .constant
        material.writesToDepthBuffer = false
        geometry.firstMaterial = material

        let marker = SCNNode(geometry: geometry)
        marker.position = SCNVector3(0, verticalOffset, 0)
        marker.renderingOrder = 1000
        return marker
    }

    private static let lowDetailAsteroidGeometries: [SCNGeometry] = makeAsteroidGeometries(segmentCount: 5)
    private static let highDetailAsteroidGeometries: [SCNGeometry] = makeAsteroidGeometries(segmentCount: 14)

    private static func makeAsteroidGeometries(segmentCount: Int) -> [SCNGeometry] {
        let colors: [(CGFloat, CGFloat, CGFloat)] = [
            (0.33, 0.31, 0.28),
            (0.43, 0.39, 0.34),
            (0.27, 0.28, 0.29)
        ]

        return colors.map { color in
            let sphere = SCNSphere(radius: 1)
            sphere.segmentCount = segmentCount
            let material = SCNMaterial()
            material.diffuse.contents = sceneColor(
                red: color.0,
                green: color.1,
                blue: color.2
            )
            material.specular.contents = sceneColor(white: 0.08)
            material.shininess = 0.08
            sphere.firstMaterial = material
            return sphere
        }
    }

    private static func detailedAsteroidGeometry(
        highDetail: Bool,
        materialVariant: Int
    ) -> SCNGeometry {
        let geometries = highDetail
            ? highDetailAsteroidGeometries
            : lowDetailAsteroidGeometries
        return geometries[materialVariant % geometries.count]
    }

    private static func addCataloguedStarSystem(_ starSystem: StarSystem, to scene: SCNScene) {
        guard let definition = cataloguedSystem(for: starSystem) else { return }
        let systemRoot = CataloguedSystemRootNode()
        systemRoot.name = definition.rootName

        for star in definition.stars {
            if let orbit = star.orbit {
                addCataloguedOrbitRing(
                    orbit,
                    named: "\(star.name) Orbit Ring",
                    color: sceneColor(white: 0.34, alpha: 0.48),
                    to: systemRoot
                )
            }

            let geometry = SCNSphere(radius: star.radius)
            geometry.segmentCount = 96
            geometry.firstMaterial = cataloguedStarMaterial(color: star.color)
            let starAnchor = SCNNode()
            starAnchor.name = cataloguedStarAnchorName(star.name)
            starAnchor.position = star.orbit?.position(at: Date()) ?? SCNVector3Zero
            systemRoot.addChildNode(starAnchor)

            let starNode = SCNNode(geometry: geometry)
            starNode.name = star.name
            starAnchor.addChildNode(starNode)
            addDistanceMarker(named: star.name, radius: star.radius, to: starNode)

            let light = SCNLight()
            light.type = .omni
            light.intensity = min(max(6_500 * star.luminosityScale, 180), 30_000)
            light.attenuationStartDistance = 0.01
            light.attenuationEndDistance = max(2, 32 * sqrt(star.luminosityScale))
            let lightNode = SCNNode()
            lightNode.light = light
            starNode.addChildNode(lightNode)
        }

        for planet in definition.planets {
            guard let host = systemRoot.childNode(
                withName: cataloguedStarAnchorName(planet.hostStarName),
                recursively: false
            ) else { continue }
            addCataloguedOrbitRing(
                planet.orbit,
                named: "\(planet.name) Orbit Ring",
                color: orbitGuideColor,
                to: host
            )

            let geometry = SCNSphere(radius: planet.radius)
            geometry.segmentCount = 64
            geometry.firstMaterial = cataloguedPlanetMaterial(for: planet)
            let planetNode = SCNNode(geometry: geometry)
            planetNode.name = planet.name
            planetNode.position = planet.orbit.position(at: Date())
            host.addChildNode(planetNode)
            addDistanceMarker(named: planet.name, radius: planet.radius, to: planetNode)
        }

        addMinorBodyBelts(definition.belts, to: systemRoot)

        scene.rootNode.addChildNode(systemRoot)
    }

    private static func cataloguedStarAnchorName(_ starName: String) -> String {
        "\(starName) Planetary System Anchor"
    }

    private static func addCataloguedOrbitRing(
        _ orbit: CataloguedOrbit,
        named name: String,
        color: Any,
        to parent: SCNNode
    ) {
        let ring = SCNNode(geometry: trajectoryGeometry(
            positions: orbit.ringPositions(sampleCount: 2_048),
            color: color
        ))
        ring.name = name
        ring.renderingOrder = -5
        parent.addChildNode(ring)
    }

    private static func cataloguedStarMaterial(
        color: (red: CGFloat, green: CGFloat, blue: CGFloat)
    ) -> SCNMaterial {
        let material = SCNMaterial()
        let texture = tintedStellarTexture(color: color, width: 1_024)
        material.diffuse.contents = texture
        material.emission.contents = texture
        configureBodyTextureSampling(material.diffuse)
        configureBodyTextureSampling(material.emission)
        material.lightingModel = .constant
        return material
    }

    private static func cataloguedPlanetMaterial(
        for planet: CataloguedPlanet
    ) -> SCNMaterial {
        let material = SCNMaterial()
        let radiusEarth = planet.radius / earthRadiusAU
        material.diffuse.contents = predictedSurfaceTexture(
            named: planet.name,
            family: radiusEarth >= 4 ? .gasGiant : .rocky,
            base: planet.color,
            width: 1_024
        )
        configureBodyTextureSampling(material.diffuse)
        material.specular.contents = sceneColor(white: 0.18)
        material.shininess = 0.25
        return material
    }

    /// Builds a normalized copy of the same geometry and material used by the
    /// live simulation. The archive can therefore present an object up close
    /// without constructing a second full astronomical scene.
    static func archivePreviewNode(named name: String) -> SCNNode? {
        let container = SCNNode()
        let bodyNode: SCNNode
        let physicalRadius: CGFloat

        let archiveBelts = beltDefinitions + cataloguedSystems.flatMap(\.belts)
        if let belt = archiveBelts.first(where: { $0.id == name }) {
            bodyNode = SCNNode(geometry: distantBeltGeometry(for: belt))
            physicalRadius = belt.outerRadius
        } else if name == "Sun" {
            let geometry = SCNSphere(radius: sunRadius)
            geometry.segmentCount = 96
            geometry.firstMaterial = sunSurfaceMaterial()
            bodyNode = SCNNode(geometry: geometry)
            physicalRadius = sunRadius
        } else if let planet = Planet.modelPlanets.first(where: { $0.name == name }) {
            let geometry = SCNSphere(radius: planet.visualRadius)
            geometry.segmentCount = 96
            geometry.firstMaterial = planetSurfaceMaterial(for: planet)
            bodyNode = SCNNode(geometry: geometry)
            if let ring = planet.ring {
                addPlanetaryRing(ring, to: bodyNode)
            }
            physicalRadius = planet.visualRadius
        } else if let moon = satelliteMoons.first(where: { $0.name == name }) {
            let renderedRadius = max(moon.radius, minimumRenderedMoonRadius)
            let geometry = SCNSphere(radius: renderedRadius)
            geometry.segmentCount = 96
            geometry.firstMaterial = moonSurfaceMaterial(named: moon.name)
            bodyNode = SCNNode(geometry: geometry)
            physicalRadius = renderedRadius
        } else if let star = cataloguedSystems.lazy.flatMap(\.stars).first(where: { $0.name == name }) {
            let geometry = SCNSphere(radius: star.radius)
            geometry.segmentCount = 96
            geometry.firstMaterial = cataloguedStarMaterial(color: star.color)
            bodyNode = SCNNode(geometry: geometry)
            physicalRadius = star.radius
        } else if let planet = cataloguedSystems.lazy.flatMap(\.planets).first(where: { $0.name == name }) {
            let geometry = SCNSphere(radius: planet.radius)
            geometry.segmentCount = 96
            geometry.firstMaterial = cataloguedPlanetMaterial(for: planet)
            bodyNode = SCNNode(geometry: geometry)
            physicalRadius = planet.radius
        } else if name == "Pluto" {
            let radius = au(1_188.3)
            let geometry = SCNSphere(radius: radius)
            geometry.segmentCount = 96
            geometry.firstMaterial = moonSurfaceMaterial(named: name)
            bodyNode = SCNNode(geometry: geometry)
            physicalRadius = radius
        } else {
            return nil
        }

        bodyNode.name = name
        container.addChildNode(bodyNode)
        let normalization = 1 / max(physicalRadius, 0.000_000_001)
        container.scale = SCNVector3(normalization, normalization, normalization)
        return container
    }

    private static func addSun(to solarSystem: SCNNode) {
        // The Sun anchors the real scale of the whole model. Planet sizes and
        // orbit distances are proportional to this radius instead of being
        // visually exaggerated independently.
        let sunGeometry = SCNSphere(radius: sunRadius)
        sunGeometry.segmentCount = 96
        sunGeometry.firstMaterial = sunSurfaceMaterial()

        let sun = SCNNode(geometry: sunGeometry)
        sun.name = "Sun"
        solarSystem.addChildNode(sun)
        addDistanceMarker(named: "Sun", radius: sunRadius, to: sun)

        let sunLight = SCNLight()
        sunLight.type = .omni
        sunLight.intensity = 6_500
        sunLight.attenuationStartDistance = 0.02
        sunLight.attenuationEndDistance = 32

        let lightNode = SCNNode()
        lightNode.light = sunLight
        sun.addChildNode(lightNode)
    }

    private static func addPlanet(_ planet: Planet, to solarSystem: SCNNode) {
        // The old circular orbit scaffold remains only as a stable hierarchy for
        // labels and moons. Solar System placement is hidden until Horizons data
        // supplies an actual position.
        let orbitPlaneNode = SCNNode()
        orbitPlaneNode.name = "\(planet.name) Tilted Orbit Plane"
        orbitPlaneNode.eulerAngles = planet.orbitTilt
        solarSystem.addChildNode(orbitPlaneNode)

        let orbitSpinnerNode = SCNNode()
        orbitSpinnerNode.name = "\(planet.name) Orbit Spinner"
        orbitPlaneNode.addChildNode(orbitSpinnerNode)

        let planetGeometry = SCNSphere(radius: planet.visualRadius)
        planetGeometry.segmentCount = 64
        planetGeometry.firstMaterial = planetSurfaceMaterial(for: planet)

        let planetNode = SCNNode(geometry: planetGeometry)
        planetNode.name = planet.name
        planetNode.position = SCNVector3Zero
        planetNode.opacity = 0
        planetNode.eulerAngles.z = planet.axialTilt
        orbitSpinnerNode.addChildNode(planetNode)
        addDistanceMarker(named: planet.name, radius: planet.visualRadius, to: planetNode)

        if let ring = planet.ring {
            addPlanetaryRing(ring, to: planetNode)
        }

        addMoons(for: planet.name, to: planetNode)

        // Planet orbit and rotation are applied from absolute simulation time
        // in applySimulationTime(_:to:) rather than SCNActions. This keeps
        // low-speed motion mathematically correct instead of waiting for large
        // action-speed multipliers to become visible.
    }

    static func addMoons(for parentName: String, to planetNode: SCNNode) {
        // Every listed moon is modeled as a real-scale satellite of its parent
        // planet. Radius, orbital distance, orbital period, and rotation
        // period all use the same AU/second scale as the planets.
        for moon in satelliteMoons where moon.parentName == parentName {
            addMoon(named: moon.name, to: planetNode)
        }
    }

    static func addMoon(named moonName: String, to planetNode: SCNNode) {
        // The staged loader calls this for one moon per frame. Keeping the
        // lookup and duplicate guard in the scene factory also makes this API
        // safe for future systems that may request individual satellites.
        guard
            let moon = satelliteMoons.first(where: { $0.name == moonName }),
            let moonAnchor = ephemerisMoonAnchor(for: moon, near: planetNode, createIfNeeded: true),
            moonAnchor.childNode(withName: "\(moon.name) Tilted Orbit Plane", recursively: false) == nil
        else { return }

        addSatelliteMoon(moon, to: moonAnchor)
    }

    static func removeMoons(for parentName: String, from planetNode: SCNNode) {
        // Lazy systems are removed as whole tilted-orbit subtrees. The moon
        // geometry, marker text, orbit ring, and spinner all live inside that
        // parent, so removal is cheap and complete.
        for moon in satelliteMoons where moon.parentName == parentName {
            ephemerisMoonAnchor(for: moon, near: planetNode, createIfNeeded: false)?
                .childNode(withName: "\(moon.name) Tilted Orbit Plane", recursively: false)?
                .removeFromParentNode()
        }
    }

    private static func ephemerisMoonAnchor(for moon: PlanetMoon, near planetNode: SCNNode, createIfNeeded: Bool) -> SCNNode? {
        guard let solarSystem = planetNode.parent?.parent?.parent else { return nil }
        if let existingAnchor = solarSystem.childNode(withName: moon.ephemerisOrbitAnchorName, recursively: false) {
            return existingAnchor
        }
        guard createIfNeeded else { return nil }

        let anchor = SCNNode()
        anchor.name = moon.ephemerisOrbitAnchorName
        solarSystem.addChildNode(anchor)
        return anchor
    }

    private static func addSatelliteMoon(_ moon: PlanetMoon, to moonAnchor: SCNNode) {
        let moonOrbitPlaneNode = SCNNode()
        moonOrbitPlaneNode.name = "\(moon.name) Tilted Orbit Plane"
        moonOrbitPlaneNode.eulerAngles = moon.orbitTilt
        moonOrbitPlaneNode.opacity = 1
        moonAnchor.addChildNode(moonOrbitPlaneNode)

        addOrbitRing(
            radius: moon.orbitRadius,
            color: sceneColor(white: 0.75, alpha: 0.65),
            to: moonOrbitPlaneNode,
            name: moon.orbitRingName,
            opacity: 0,
            segmentCount: moonOrbitSegmentCount
        )

        let moonOrbitSpinnerNode = SCNNode()
        moonOrbitSpinnerNode.name = moon.orbitSpinnerName
        moonOrbitPlaneNode.addChildNode(moonOrbitSpinnerNode)

        let moonGeometry = SCNSphere(radius: max(moon.radius, minimumRenderedMoonRadius))
        moonGeometry.segmentCount = 48
        moonGeometry.firstMaterial = moonSurfaceMaterial(named: moon.name)

        let moonNode = SCNNode(geometry: moonGeometry)
        moonNode.name = moon.name
        moonNode.position = SCNVector3Zero
        moonNode.opacity = 0
        moonNode.eulerAngles.z = moon.axialTilt
        moonOrbitSpinnerNode.addChildNode(moonNode)
        addDistanceMarker(named: moon.name, radius: moon.radius, to: moonNode)

        // Moon orbit and rotation are applied from absolute simulation time in
        // applySimulationTime(_:to:), matching the planet animation system.
    }

    private static func addOrbitRing(radius: CGFloat, color: Any, to orbitPlaneNode: SCNNode, name: String = "Orbit Ring", opacity: CGFloat = 1, segmentCount: Int = 512) {
        // The visible orbit is generated from the exact same local-space circle
        // the planet follows: x = cos(t) * radius, z = sin(t) * radius, y = 0.
        // Because this node is added to the same tilted orbitPlaneNode as the
        // animated orbitSpinnerNode, the guide line and planet path match.
        let ringGeometry = orbitPathGeometry(radius: radius, color: color, segmentCount: segmentCount)
        let ringNode = SCNNode(geometry: ringGeometry)
        ringNode.name = name
        ringNode.opacity = opacity
        orbitPlaneNode.addChildNode(ringNode)
    }

    private static func orbitPathGeometry(radius: CGFloat, color: Any, segmentCount: Int) -> SCNGeometry {
        // Build a closed line loop from short line segments. A line loop makes
        // the orbital guide independent of torus orientation, so the rendered
        // ring cannot drift away from the animated planet path.
        let vertices = (0..<segmentCount).map { index in
            let angle = CGFloat(index) / CGFloat(segmentCount) * .pi * 2
            return SCNVector3(cos(angle) * radius, 0, sin(angle) * radius)
        }

        var indices: [Int32] = []
        for index in 0..<segmentCount {
            indices.append(Int32(index))
            indices.append(Int32((index + 1) % segmentCount))
        }

        let source = SCNGeometrySource(vertices: vertices)
        let element = SCNGeometryElement(indices: indices, primitiveType: .line)
        let geometry = SCNGeometry(sources: [source], elements: [element])
        geometry.firstMaterial = orbitLineMaterial(color: color)
        return geometry
    }

    private static func trajectoryGeometry(positions: [SCNVector3], color: Any) -> SCNGeometry {
        var indices: [Int32] = []
        indices.reserveCapacity(max(positions.count - 1, 0) * 2)
        for index in 0..<(positions.count - 1) {
            indices.append(Int32(index))
            indices.append(Int32(index + 1))
        }

        let source = SCNGeometrySource(vertices: positions)
        let element = SCNGeometryElement(indices: indices, primitiveType: .line)
        let geometry = SCNGeometry(sources: [source], elements: [element])
        geometry.firstMaterial = orbitLineMaterial(color: color)
        return geometry
    }

    private static func moonTrailGeometry(positions: [SCNVector3], color: Any) -> SCNGeometry {
        var lineIndices: [Int32] = []
        lineIndices.reserveCapacity(max(positions.count - 1, 0) * 2)
        for index in 0..<(positions.count - 1) {
            lineIndices.append(Int32(index))
            lineIndices.append(Int32(index + 1))
        }

        let source = SCNGeometrySource(vertices: positions)
        let lineElement = SCNGeometryElement(indices: lineIndices, primitiveType: .line)

        // A screen-space point at every recorded sample supplies a restrained
        // glow that cannot shrink below one pixel. This keeps a path readable
        // at the same long ranges as its parent planet's distance marker.
        let pointIndices = positions.indices.map(Int32.init)
        let glowElement = SCNGeometryElement(indices: pointIndices, primitiveType: .point)
        glowElement.pointSize = 1
        glowElement.minimumPointScreenSpaceRadius = 0.75
        glowElement.maximumPointScreenSpaceRadius = 1.25

        let lineMaterial = orbitLineMaterial(color: color)
        let glowMaterial = orbitLineMaterial(color: color)
        glowMaterial.blendMode = .add
        glowMaterial.readsFromDepthBuffer = false
        glowMaterial.writesToDepthBuffer = false

        let geometry = SCNGeometry(
            sources: [source],
            elements: [lineElement, glowElement]
        )
        geometry.materials = [lineMaterial, glowMaterial]
        return geometry
    }

    private static func orbitLineMaterial(color: Any) -> SCNMaterial {
        // Orbit lines are self-lit so they remain visible even when the camera
        // views them from the dark side of the Sun-lit model.
        let material = SCNMaterial()
        material.diffuse.contents = color
        material.emission.contents = color
        material.lightingModel = .constant
        material.isDoubleSided = true
        return material
    }

    private static func addPlanetaryRing(_ ring: PlanetaryRing, to planetNode: SCNNode) {
        // Saturn and Uranus get simple flat torus rings so they are immediately
        // identifiable even in the compressed model scale.
        let ringGeometry = SCNTorus(ringRadius: ring.radius, pipeRadius: ring.thickness)
        ringGeometry.ringSegmentCount = 160
        ringGeometry.pipeSegmentCount = 8
        ringGeometry.firstMaterial = material(diffuse: ring.color, emission: ring.color)

        let ringNode = SCNNode(geometry: ringGeometry)
        ringNode.name = "Planetary Ring"
        ringNode.eulerAngles = SCNVector3(.pi / 2, 0, ring.tilt)
        planetNode.addChildNode(ringNode)
    }

    private static func material(diffuse: Any, emission: Any? = nil) -> SCNMaterial {
        // Shared material helper used by the Sun, planets, and orbit rings.
        // Constant emission is used sparingly so dark orbit guides remain
        // visible from any camera angle inside the large skybox.
        let material = SCNMaterial()
        material.diffuse.contents = diffuse
        material.emission.contents = emission
        material.specular.contents = sceneColor(white: 0.25)
        material.shininess = 0.35
        return material
    }

    private static func sunSurfaceMaterial() -> SCNMaterial {
        // The Sun's photographic map is also used for emission so the surface
        // remains self-lit. bodyTexture keeps the procedural map as a safe
        // fallback if the bundled resource cannot be decoded.
        let material = SCNMaterial()
        let texture = bodyTexture(named: "Sun", size: 1024)
        material.diffuse.contents = texture
        material.emission.contents = texture
        configureBodyTextureSampling(material.diffuse)
        configureBodyTextureSampling(material.emission)
        material.specular.contents = sceneColor(white: 0.08)
        material.shininess = 0.15
        return material
    }

    private static func planetSurfaceMaterial(for planet: Planet) -> SCNMaterial {
        // Prefer the bundled Solar System Scope equirectangular map for each
        // planet. bodyTexture retains the old procedural generator as a robust
        // fallback, so one missing/corrupt image never makes a body disappear.
        let material = SCNMaterial()
        material.diffuse.contents = bodyTexture(named: planet.name, size: 1024)
        configureBodyTextureSampling(material.diffuse)
        material.emission.contents = planet.emissionColor
        material.specular.contents = planet.specularColor
        material.shininess = planet.shininess
        return material
    }

    private static let photographedMoonSurfaceMaterialCache = NSCache<NSString, SCNMaterial>()

    private static func moonSurfaceMaterial(named name: String) -> SCNMaterial {
        let cacheKey = name as NSString
        if let cachedMaterial = photographedMoonSurfaceMaterialCache.object(forKey: cacheKey) {
            return cachedMaterial
        }

        let material = SCNMaterial()
        material.diffuse.contents = bundledBodyTexture(named: name) ??
            predictedMoonTexture(named: name, width: 1_024)
        configureBodyTextureSampling(material.diffuse)
        material.specular.contents = sceneColor(white: 0.08)
        material.shininess = 0.12
        photographedMoonSurfaceMaterialCache.setObject(material, forKey: cacheKey)
        return material
    }

    private static func addDistanceMarker(
        named name: String,
        radius: CGFloat,
        to bodyNode: SCNNode,
        authoredTextWorldHeight: CGFloat? = nil
    ) {
        // Markers share the body's positional parent but are not children of
        // the rotating body itself. This keeps axial rotation—especially the
        // deliberately fast Sun rotation—from moving the label attachment.
        guard let markerParent = bodyNode.parent else { return }
        let markerRoot = DistanceMarkerNode()
        markerRoot.name = "\(name) Distance Marker"
        markerRoot.position = SCNVector3(
            bodyNode.position.x,
            bodyNode.position.y + radius + 0.00001,
            bodyNode.position.z
        )
        markerRoot.opacity = 1

        let billboard = SCNBillboardConstraint()
        billboard.freeAxes = .all
        markerRoot.constraints = [billboard]

        let textGeometry = SCNText(string: name, extrusionDepth: 0.15)
        textGeometry.flatness = 0.2
        textGeometry.firstMaterial = markerMaterial()

        let textNode = SCNNode(geometry: textGeometry)
        let bounds = textGeometry.boundingBox
        textNode.pivot = SCNMatrix4MakeTranslation(
            (bounds.min.x + bounds.max.x) / 2,
            bounds.min.y,
            0
        )
        // The un-compensated text is only a fraction of its object's real
        // radius. updateDistanceMarkers later applies inverse-radius and
        // distance compensation so this remains a stable screen-space label.
        let defaultTextScale = radius * 0.24
        let unscaledTextHeight = CGFloat(bounds.max.y - bounds.min.y)
        let textScale: CGFloat
        if let authoredTextWorldHeight, unscaledTextHeight > 0 {
            // A mission label's true authored height is one quarter of its
            // displayed 10 km probe diameter. Store the inverse adjustment on
            // the root so distance compensation restores the same apparent
            // size as a planet label without making the underlying text huge.
            textScale = authoredTextWorldHeight / unscaledTextHeight
            markerRoot.authoredScaleCompensation = defaultTextScale / textScale
        } else {
            textScale = defaultTextScale
        }
        textNode.scale = SCNVector3(textScale, textScale, textScale)
        textNode.position = SCNVector3(0, 0, 0)
        markerRoot.addChildNode(textNode)

        markerParent.addChildNode(markerRoot)
    }

    private static func markerMaterial() -> SCNMaterial {
        // White, self-lit marker material so distant labels are readable even
        // on the dark side of an orbit.
        let material = SCNMaterial()
        material.diffuse.contents = markerUnlockedColor
        material.emission.contents = markerUnlockedColor
        material.lightingModel = .constant
        material.isDoubleSided = true
        return material
    }

    struct Planet {
        // Planet describes both what a planet looks like and how it moves.
        // Keeping this in data makes the scene builder easier to adjust:
        // change orbitRadius for scale, orbitTilt for 3D path angle, and the
        // two durations for animation speed.
        let name: String
        let orbitRadius: CGFloat
        let visualRadius: CGFloat
        let emissionColor: Any?
        let specularColor: Any
        let shininess: CGFloat
        let orbitColor: Any
        let orbitTilt: SCNVector3
        let axialTilt: CGFloat
        let orbitDuration: TimeInterval
        let rotationDuration: TimeInterval
        let ring: PlanetaryRing?

        // These radii and orbital distances are all direct AU values. One
        // simulation unit is one astronomical unit, so Earth's orbitRadius is
        // 1.0 and every planet's visualRadius is its real radius in AU.
        static let modelPlanets: [Planet] = [
            Planet(name: "Mercury", orbitRadius: astronomicalUnitScale * 0.387, visualRadius: 0.00001631, emissionColor: nil, specularColor: sceneColor(white: 0.08), shininess: 0.12, orbitColor: orbitGuideColor, orbitTilt: SCNVector3(degrees(7), degrees(2), degrees(-3)), axialTilt: degrees(2), orbitDuration: 7_600_521.6, rotationDuration: 5_067_360, ring: nil),
            Planet(name: "Venus", orbitRadius: astronomicalUnitScale * 0.723, visualRadius: 0.00004045, emissionColor: nil, specularColor: sceneColor(white: 0.18), shininess: 0.25, orbitColor: orbitGuideColor, orbitTilt: SCNVector3(degrees(3), degrees(-4), degrees(6)), axialTilt: degrees(177), orbitDuration: 19_414_166.4, rotationDuration: -20_997_000, ring: nil),
            Planet(name: "Earth", orbitRadius: astronomicalUnitScale, visualRadius: 0.00004259, emissionColor: sceneColor(red: 0.01, green: 0.03, blue: 0.07), specularColor: sceneColor(white: 0.42), shininess: 0.75, orbitColor: orbitGuideColor, orbitTilt: SCNVector3(degrees(0), degrees(0), degrees(0)), axialTilt: degrees(23.5), orbitDuration: 31_558_118.4, rotationDuration: 86_164.2, ring: nil),
            Planet(name: "Mars", orbitRadius: astronomicalUnitScale * 1.524, visualRadius: 0.00002266, emissionColor: nil, specularColor: sceneColor(white: 0.12), shininess: 0.18, orbitColor: orbitGuideColor, orbitTilt: SCNVector3(degrees(5), degrees(7), degrees(-2)), axialTilt: degrees(25), orbitDuration: 59_355_072, rotationDuration: 88_642.4, ring: nil),
            Planet(name: "Jupiter", orbitRadius: astronomicalUnitScale * 5.203, visualRadius: 0.00046733, emissionColor: nil, specularColor: sceneColor(white: 0.18), shininess: 0.3, orbitColor: orbitGuideColor, orbitTilt: SCNVector3(degrees(-4), degrees(11), degrees(3)), axialTilt: degrees(3), orbitDuration: 374_335_776, rotationDuration: 35_730, ring: nil),
            Planet(name: "Saturn", orbitRadius: astronomicalUnitScale * 9.537, visualRadius: 0.00038926, emissionColor: nil, specularColor: sceneColor(white: 0.2), shininess: 0.32, orbitColor: orbitGuideColor, orbitTilt: SCNVector3(degrees(9), degrees(-13), degrees(5)), axialTilt: degrees(26.7), orbitDuration: 929_594_608, rotationDuration: 38_362, ring: PlanetaryRing(radius: 0.000936, thickness: 0.000012, tilt: degrees(18), color: sceneColor(red: 0.88, green: 0.78, blue: 0.55))),
            Planet(name: "Uranus", orbitRadius: astronomicalUnitScale * 19.191, visualRadius: 0.00016953, emissionColor: nil, specularColor: sceneColor(white: 0.24), shininess: 0.45, orbitColor: orbitGuideColor, orbitTilt: SCNVector3(degrees(-13), degrees(9), degrees(-8)), axialTilt: degrees(98), orbitDuration: 2_651_218_560, rotationDuration: -62_064, ring: PlanetaryRing(radius: 0.00034, thickness: 0.000006, tilt: degrees(82), color: sceneColor(red: 0.60, green: 0.90, blue: 0.94))),
            Planet(name: "Neptune", orbitRadius: astronomicalUnitScale * 30.07, visualRadius: 0.00016459, emissionColor: nil, specularColor: sceneColor(white: 0.26), shininess: 0.48, orbitColor: orbitGuideColor, orbitTilt: SCNVector3(degrees(6), degrees(16), degrees(11)), axialTilt: degrees(28), orbitDuration: 5_200_329_600, rotationDuration: 57_996, ring: nil)
        ]
    }

    struct PlanetaryRing {
        // Planetary rings are separate from orbit rings. They move and rotate
        // with the planet rather than staying around the Sun.
        let radius: CGFloat
        let thickness: CGFloat
        let tilt: CGFloat
        let color: Any
    }

    private static func degrees(_ value: CGFloat) -> CGFloat {
        // SceneKit expects radians, but orbital and axial tilt values are much
        // easier to read and edit in degrees.
        value * .pi / 180
    }

    private static func au(_ kilometers: CGFloat) -> CGFloat {
        // Converts real kilometer measurements into simulation units. Because
        // one simulation unit equals one astronomical unit, this keeps moon
        // radii and moon orbits on the same scale as the planets.
        kilometers / kilometersPerAstronomicalUnit
    }

    private static func days(_ value: TimeInterval) -> TimeInterval {
        // Moon orbital periods are commonly listed in days; the simulation
        // clock operates in seconds, so this keeps data entries readable.
        value * 24 * 60 * 60
    }

    private static func angle(for elapsedSeconds: TimeInterval, duration: TimeInterval) -> CGFloat {
        // Converts absolute simulation time into an orbital/rotational angle.
        // Using absolute time keeps every body at the correct position for the
        // current time factor, even when the per-frame movement is extremely
        // small at low acceleration values.
        guard duration != 0 else { return 0 }
        let magnitude = abs(duration)
        let progress = elapsedSeconds.truncatingRemainder(dividingBy: magnitude) / magnitude
        return CGFloat(progress) * .pi * 2 * (duration < 0 ? -1 : 1)
    }

    static func beltRotationAngle(
        for definition: BeltDefinition,
        elapsedSeconds: TimeInterval
    ) -> CGFloat {
        // SceneKit's positive Y rotation advances x/z polar angles in the
        // opposite sign, hence the negative Keplerian phase here.
        -angle(for: elapsedSeconds, duration: definition.representativeOrbitPeriod)
    }

    private static var orbitGuideColor: Any {
        // Shared color for the orbit path lines. Alpha keeps the guides visible
        // without overpowering the planets themselves.
        sceneColor(white: 0.42, alpha: 0.55)
    }

    private static var backgroundColor: Any {
        // The scene background is black behind the star-textured sky sphere.
        #if canImport(UIKit)
        return UIColor.black
        #elseif canImport(AppKit)
        return NSColor.black
        #endif
    }

    private static func sceneColor(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat = 1) -> Any {
        // Converts platform-neutral color requests into UIColor or NSColor.
        #if canImport(UIKit)
        return UIColor(red: red, green: green, blue: blue, alpha: alpha)
        #elseif canImport(AppKit)
        return NSColor(calibratedRed: red, green: green, blue: blue, alpha: alpha)
        #endif
    }

    private static func sceneColor(white: CGFloat, alpha: CGFloat = 1) -> Any {
        // Grayscale companion to sceneColor(red:green:blue:alpha:).
        #if canImport(UIKit)
        return UIColor(white: white, alpha: alpha)
        #elseif canImport(AppKit)
        return NSColor(calibratedWhite: white, alpha: alpha)
        #endif
    }

    static let solarSystemScopeTextureFilenames: [String: String] = [
        "Sun": "2k_sun",
        "Mercury": "2k_mercury",
        "Venus": "2k_venus_atmosphere",
        "Earth": "2k_earth_daymap",
        "Moon": "2k_moon",
        "Mars": "2k_mars",
        "Jupiter": "2k_jupiter",
        "Saturn": "2k_saturn",
        "Uranus": "2k_uranus",
        "Neptune": "2k_neptune",
    ]

    static let nasaMoonTextureFilenames: [String: String] = [
        "Phobos": "Mars - Phobos",
        "Deimos": "Mars - Deimos",
        "Io": "Jupiter - Io (A)",
        "Europa": "Jupiter - Europa",
        "Ganymede": "Jupiter - Ganymede",
        "Callisto": "Jupiter - Callisto",
        "Mimas": "Saturn - Mimas",
        "Enceladus": "Saturn - Enceladus",
        "Tethys": "Saturn - Tethys",
        "Dione": "Saturn - Dione",
        "Rhea": "Saturn - Rhea",
        "Titan": "Saturn - Titan",
        "Iapetus": "Saturn - Iapetus",
    ]

    static let usgsMoonTextureFilenames: [String: String] = [
        "Triton": "Neptune - Triton",
    ]

    private static func bundledBodyTexture(named name: String) -> Any? {
        let filename = usgsMoonTextureFilenames[name]
            ?? nasaMoonTextureFilenames[name]
            ?? solarSystemScopeTextureFilenames[name]
        guard
            let filename,
            let url = Bundle.main.url(forResource: filename, withExtension: "jpg")
        else { return nil }

        #if canImport(UIKit)
        return UIImage(contentsOfFile: url.path)
        #elseif canImport(AppKit)
        return NSImage(contentsOf: url)
        #endif
    }

    private static func configureBodyTextureSampling(_ property: SCNMaterialProperty) {
        // Longitude wraps at the map seam; latitude clamps at the poles.
        // Trilinear filtering reduces shimmer as the textured spheres recede.
        property.wrapS = .repeat
        property.wrapT = .clamp
        property.magnificationFilter = .linear
        property.minificationFilter = .linear
        property.mipFilter = .linear
    }

    private static func bodyTexture(named name: String, size: Int) -> Any {
        if let bundledTexture = bundledBodyTexture(named: name) {
            return bundledTexture
        }

        // Generate a self-contained equirectangular fallback when an asset is
        // unavailable. The fallback still identifies every supported body.
        #if canImport(UIKit)
        let rect = CGRect(x: 0, y: 0, width: size, height: size)
        let renderer = UIGraphicsImageRenderer(size: rect.size)
        return renderer.image { ctx in
            drawBodyTexture(named: name, size: size, in: ctx.cgContext)
        }
        #elseif canImport(AppKit)
        let img = NSImage(size: NSSize(width: size, height: size))
        img.lockFocus()
        defer { img.unlockFocus() }
        if let ctx = NSGraphicsContext.current?.cgContext {
            drawBodyTexture(named: name, size: size, in: ctx)
        }
        return img
        #endif
    }

    private enum PredictedSurfaceFamily {
        case rocky
        case icy
        case gasGiant
    }

    private static func predictedMoonTexture(named name: String, width: Int) -> Any {
        // These categories describe plausible appearance only. They are never
        // used as evidence about an unresolved surface and stay separate from
        // the bundled observed-image dictionaries above.
        let appearance: (
            family: PredictedSurfaceFamily,
            base: (red: CGFloat, green: CGFloat, blue: CGFloat)
        )
        switch name {
        case "Metis":
            appearance = (.rocky, (0.38, 0.26, 0.20))
        case "Amalthea":
            appearance = (.rocky, (0.48, 0.25, 0.17))
        case "Thebe":
            appearance = (.rocky, (0.34, 0.25, 0.21))
        case "Himalia", "Elara", "Pasiphae":
            appearance = (.rocky, (0.27, 0.25, 0.23))
        case "Phoebe":
            appearance = (.rocky, (0.22, 0.21, 0.20))
        case "Hyperion":
            appearance = (.icy, (0.66, 0.60, 0.48))
        case "Janus":
            appearance = (.icy, (0.66, 0.65, 0.61))
        case "Miranda":
            appearance = (.icy, (0.65, 0.69, 0.71))
        case "Ariel":
            appearance = (.icy, (0.71, 0.74, 0.75))
        case "Umbriel":
            appearance = (.icy, (0.37, 0.39, 0.40))
        case "Titania":
            appearance = (.icy, (0.60, 0.62, 0.61))
        case "Oberon":
            appearance = (.icy, (0.49, 0.47, 0.44))
        case "Naiad", "Thalassa", "Despina", "Galatea", "Larissa", "Hippocamp", "Proteus":
            appearance = (.icy, (0.31, 0.34, 0.36))
        case "Nereid":
            appearance = (.icy, (0.53, 0.55, 0.56))
        default:
            appearance = (.rocky, (0.50, 0.49, 0.47))
        }

        return predictedSurfaceTexture(
            named: name,
            family: appearance.family,
            base: appearance.base,
            width: width
        )
    }

    private static func predictedSurfaceTexture(
        named name: String,
        family: PredictedSurfaceFamily,
        base: (red: CGFloat, green: CGFloat, blue: CGFloat),
        width: Int
    ) -> Any {
        let height = max(width / 2, 1)
        #if canImport(UIKit)
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height))
        return renderer.image { rendererContext in
            drawPredictedSurface(
                named: name,
                family: family,
                base: base,
                width: width,
                height: height,
                in: rendererContext.cgContext
            )
        }
        #elseif canImport(AppKit)
        let image = NSImage(size: NSSize(width: width, height: height))
        image.lockFocus()
        defer { image.unlockFocus() }
        if let context = NSGraphicsContext.current?.cgContext {
            drawPredictedSurface(
                named: name,
                family: family,
                base: base,
                width: width,
                height: height,
                in: context
            )
        }
        return image
        #endif
    }

    private static func drawPredictedSurface(
        named name: String,
        family: PredictedSurfaceFamily,
        base: (red: CGFloat, green: CGFloat, blue: CGFloat),
        width: Int,
        height: Int,
        in context: CGContext
    ) {
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        fill(context, rect, red: base.red, green: base.green, blue: base.blue)
        var random = DeterministicRandom(seed: stableTextureSeed(for: name))

        switch family {
        case .rocky:
            for _ in 0..<520 {
                let shade = random.next(in: -0.16...0.15)
                let radius = random.next(in: 2...24)
                fillEllipse(
                    context,
                    CGRect(
                        x: random.next(in: -radius...CGFloat(width)),
                        y: random.next(in: -radius...CGFloat(height)),
                        width: radius * random.next(in: 0.8...2.3),
                        height: radius
                    ),
                    red: clampedColor(base.red + shade),
                    green: clampedColor(base.green + shade),
                    blue: clampedColor(base.blue + shade),
                    alpha: 0.22
                )
            }
            context.setLineWidth(1.2)
            for _ in 0..<260 {
                let radius = random.next(in: 4...42)
                strokeEllipse(
                    context,
                    CGRect(
                        x: random.next(in: 0...CGFloat(width)),
                        y: random.next(in: 0...CGFloat(height)),
                        width: radius * random.next(in: 1.0...1.8),
                        height: radius
                    ),
                    red: clampedColor(base.red * 0.42),
                    green: clampedColor(base.green * 0.42),
                    blue: clampedColor(base.blue * 0.42),
                    alpha: 0.28
                )
            }

        case .icy:
            for _ in 0..<480 {
                let shade = random.next(in: -0.13...0.16)
                let radius = random.next(in: 4...34)
                fillEllipse(
                    context,
                    CGRect(
                        x: random.next(in: -radius...CGFloat(width)),
                        y: random.next(in: -radius...CGFloat(height)),
                        width: radius * random.next(in: 1.2...3.4),
                        height: radius
                    ),
                    red: clampedColor(base.red + shade),
                    green: clampedColor(base.green + shade),
                    blue: clampedColor(base.blue + shade * 1.08),
                    alpha: 0.20
                )
            }
            context.setLineCap(.round)
            for _ in 0..<95 {
                let start = CGPoint(
                    x: random.next(in: 0...CGFloat(width)),
                    y: random.next(in: 0...CGFloat(height))
                )
                let length = random.next(in: 30...180)
                context.setStrokeColor(cgColor(
                    red: clampedColor(base.red * 0.55),
                    green: clampedColor(base.green * 0.60),
                    blue: clampedColor(base.blue * 0.68),
                    alpha: 0.25
                ))
                context.setLineWidth(random.next(in: 0.7...2.4))
                context.move(to: start)
                context.addCurve(
                    to: CGPoint(
                        x: start.x + length,
                        y: start.y + random.next(in: -35...35)
                    ),
                    control1: CGPoint(
                        x: start.x + length * 0.33,
                        y: start.y + random.next(in: -24...24)
                    ),
                    control2: CGPoint(
                        x: start.x + length * 0.66,
                        y: start.y + random.next(in: -24...24)
                    )
                )
                context.strokePath()
            }

        case .gasGiant:
            var y: CGFloat = 0
            var band = 0
            while y < CGFloat(height) {
                let bandHeight = random.next(in: 8...34)
                let alternatingShade: CGFloat = band.isMultiple(of: 2) ? 0.12 : -0.10
                let shade = alternatingShade + random.next(in: -0.05...0.05)
                fill(
                    context,
                    CGRect(x: 0, y: y, width: CGFloat(width), height: bandHeight + 1),
                    red: clampedColor(base.red + shade),
                    green: clampedColor(base.green + shade * 0.82),
                    blue: clampedColor(base.blue + shade * 0.58),
                    alpha: 0.88
                )
                y += bandHeight
                band += 1
            }
            for _ in 0..<30 {
                let spotWidth = random.next(in: 24...110)
                fillEllipse(
                    context,
                    CGRect(
                        x: random.next(in: -spotWidth...CGFloat(width)),
                        y: random.next(in: 0...CGFloat(height)),
                        width: spotWidth,
                        height: spotWidth * random.next(in: 0.18...0.42)
                    ),
                    red: clampedColor(base.red + random.next(in: -0.18...0.18)),
                    green: clampedColor(base.green + random.next(in: -0.14...0.14)),
                    blue: clampedColor(base.blue + random.next(in: -0.10...0.10)),
                    alpha: 0.34
                )
            }
        }
    }

    private static func tintedStellarTexture(
        color: (red: CGFloat, green: CGFloat, blue: CGFloat),
        width: Int
    ) -> Any {
        let height = max(width / 2, 1)
        #if canImport(UIKit)
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height))
        return renderer.image { rendererContext in
            drawTintedStellarTexture(
                color: color,
                width: width,
                height: height,
                in: rendererContext.cgContext
            )
        }
        #elseif canImport(AppKit)
        let image = NSImage(size: NSSize(width: width, height: height))
        image.lockFocus()
        defer { image.unlockFocus() }
        if let context = NSGraphicsContext.current?.cgContext {
            drawTintedStellarTexture(
                color: color,
                width: width,
                height: height,
                in: context
            )
        }
        return image
        #endif
    }

    private static func drawTintedStellarTexture(
        color: (red: CGFloat, green: CGFloat, blue: CGFloat),
        width: Int,
        height: Int,
        in context: CGContext
    ) {
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        fill(context, rect, red: color.red, green: color.green, blue: color.blue)

        let sourceImage: CGImage?
        #if canImport(UIKit)
        sourceImage = (bundledBodyTexture(named: "Sun") as? UIImage)?.cgImage
        #elseif canImport(AppKit)
        sourceImage = (bundledBodyTexture(named: "Sun") as? NSImage)?.cgImage(
            forProposedRect: nil,
            context: nil,
            hints: nil
        )
        #endif

        if let sourceImage {
            // Luminosity blending preserves the Sun map's granular structure
            // while replacing its orange hue with the catalogued stellar hue.
            context.saveGState()
            context.setBlendMode(.luminosity)
            context.draw(sourceImage, in: rect)
            context.restoreGState()
        } else {
            var random = DeterministicRandom(seed: 0x5354_4152)
            for _ in 0..<700 {
                let diameter = random.next(in: 5...38)
                fillEllipse(
                    context,
                    CGRect(
                        x: random.next(in: -diameter...CGFloat(width)),
                        y: random.next(in: -diameter...CGFloat(height)),
                        width: diameter,
                        height: diameter
                    ),
                    red: min(color.red + 0.20, 1),
                    green: min(color.green + 0.20, 1),
                    blue: min(color.blue + 0.20, 1),
                    alpha: 0.16
                )
            }
        }
    }

    private static func stableTextureSeed(for name: String) -> UInt64 {
        var hash: UInt64 = 0xCBF2_9CE4_8422_2325
        for byte in name.utf8 {
            hash ^= UInt64(byte)
            hash &*= 0x0000_0100_0000_01B3
        }
        return hash
    }

    private static func clampedColor(_ value: CGFloat) -> CGFloat {
        min(max(value, 0), 1)
    }

    private static func drawBodyTexture(named name: String, size: Int, in ctx: CGContext) {
        // All drawing is done with Core Graphics colors so the same routine
        // works from both the UIKit and AppKit image renderers above.
        let rect = CGRect(x: 0, y: 0, width: size, height: size)

        switch name {
        case "Sun":
            fill(ctx, rect, red: 1.0, green: 0.46, blue: 0.02)
            for _ in 0..<900 {
                let radius = CGFloat.random(in: 8...44)
                let x = CGFloat.random(in: -radius..<CGFloat(size))
                let y = CGFloat.random(in: -radius..<CGFloat(size))
                let hot = CGFloat.random(in: 0.0...1.0)
                fillEllipse(ctx, CGRect(x: x, y: y, width: radius, height: radius),
                            red: 1.0, green: 0.42 + hot * 0.32, blue: 0.02, alpha: 0.12)
            }

        case "Mercury":
            fill(ctx, rect, red: 0.46, green: 0.44, blue: 0.41)
            drawRockTexture(in: ctx, size: size, base: (0.46, 0.44, 0.41), craterCount: 360)

        case "Moon":
            fill(ctx, rect, red: 0.53, green: 0.53, blue: 0.50)
            drawRockTexture(in: ctx, size: size, base: (0.53, 0.53, 0.50), craterCount: 420)
            for _ in 0..<120 {
                let width = CGFloat.random(in: 16...90)
                let height = CGFloat.random(in: 8...44)
                fillEllipse(ctx, CGRect(x: CGFloat.random(in: 0..<CGFloat(size)), y: CGFloat.random(in: 0..<CGFloat(size)), width: width, height: height),
                            red: 0.24, green: 0.24, blue: 0.23, alpha: 0.12)
            }

        case "Venus":
            fill(ctx, rect, red: 0.86, green: 0.68, blue: 0.36)
            drawBandedTexture(in: ctx, size: size, bands: [
                (0.95, 0.78, 0.42, 0.28),
                (0.72, 0.52, 0.26, 0.18),
                (1.00, 0.88, 0.58, 0.18)
            ], wave: true)

        case "Earth":
            fill(ctx, rect, red: 0.04, green: 0.20, blue: 0.58)
            drawContinents(in: ctx, size: size)
            drawClouds(in: ctx, size: size, count: 90, alpha: 0.32)
            fill(ctx, CGRect(x: 0, y: 0, width: size, height: size * 7 / 100), red: 0.96, green: 0.98, blue: 1.0, alpha: 0.9)
            fill(ctx, CGRect(x: 0, y: size * 93 / 100, width: size, height: size * 7 / 100), red: 0.96, green: 0.98, blue: 1.0, alpha: 0.9)

        case "Mars":
            fill(ctx, rect, red: 0.67, green: 0.24, blue: 0.12)
            drawRockTexture(in: ctx, size: size, base: (0.67, 0.24, 0.12), craterCount: 150)
            for _ in 0..<90 {
                let width = CGFloat.random(in: 20...120)
                let height = CGFloat.random(in: 8...42)
                fillEllipse(ctx, CGRect(x: CGFloat.random(in: 0..<CGFloat(size)), y: CGFloat.random(in: 0..<CGFloat(size)), width: width, height: height),
                            red: 0.34, green: 0.12, blue: 0.08, alpha: 0.18)
            }
            fill(ctx, CGRect(x: 0, y: 0, width: size, height: size * 5 / 100), red: 0.95, green: 0.88, blue: 0.78, alpha: 0.75)
            fill(ctx, CGRect(x: 0, y: size * 95 / 100, width: size, height: size * 5 / 100), red: 0.95, green: 0.88, blue: 0.78, alpha: 0.75)

        case "Jupiter":
            fill(ctx, rect, red: 0.72, green: 0.55, blue: 0.38)
            drawBandedTexture(in: ctx, size: size, bands: [
                (0.90, 0.76, 0.55, 0.65),
                (0.54, 0.31, 0.20, 0.42),
                (0.98, 0.88, 0.68, 0.48),
                (0.66, 0.42, 0.28, 0.35)
            ], wave: true)
            fillEllipse(ctx, CGRect(x: size * 62 / 100, y: size * 54 / 100, width: size * 13 / 100, height: size * 6 / 100),
                        red: 0.72, green: 0.22, blue: 0.14, alpha: 0.82)

        case "Saturn":
            fill(ctx, rect, red: 0.78, green: 0.68, blue: 0.46)
            drawBandedTexture(in: ctx, size: size, bands: [
                (0.92, 0.82, 0.58, 0.42),
                (0.62, 0.50, 0.32, 0.22),
                (0.86, 0.74, 0.50, 0.34)
            ], wave: false)

        case "Uranus":
            fill(ctx, rect, red: 0.45, green: 0.82, blue: 0.86)
            drawBandedTexture(in: ctx, size: size, bands: [
                (0.58, 0.94, 0.96, 0.18),
                (0.30, 0.66, 0.74, 0.12)
            ], wave: false)

        case "Neptune":
            fill(ctx, rect, red: 0.10, green: 0.24, blue: 0.82)
            drawBandedTexture(in: ctx, size: size, bands: [
                (0.22, 0.44, 1.00, 0.22),
                (0.04, 0.10, 0.44, 0.18)
            ], wave: true)
            fillEllipse(ctx, CGRect(x: size * 58 / 100, y: size * 44 / 100, width: size * 10 / 100, height: size * 4 / 100),
                        red: 0.03, green: 0.06, blue: 0.28, alpha: 0.45)

        default:
            fill(ctx, rect, red: 0.5, green: 0.5, blue: 0.5)
        }
    }

    private static func drawRockTexture(in ctx: CGContext, size: Int, base: (CGFloat, CGFloat, CGFloat), craterCount: Int) {
        // Craters and mottling make Mercury and Mars look rocky instead of
        // like flat colored balls.
        for _ in 0..<500 {
            let shade = CGFloat.random(in: -0.12...0.14)
            let radius = CGFloat.random(in: 2...20)
            fillEllipse(ctx, CGRect(x: CGFloat.random(in: 0..<CGFloat(size)), y: CGFloat.random(in: 0..<CGFloat(size)), width: radius, height: radius),
                        red: max(0, min(1, base.0 + shade)),
                        green: max(0, min(1, base.1 + shade)),
                        blue: max(0, min(1, base.2 + shade)),
                        alpha: 0.18)
        }

        ctx.setLineWidth(1)
        for _ in 0..<craterCount {
            let radius = CGFloat.random(in: 4...38)
            let x = CGFloat.random(in: 0..<CGFloat(size))
            let y = CGFloat.random(in: 0..<CGFloat(size))
            strokeEllipse(ctx, CGRect(x: x, y: y, width: radius, height: radius),
                          red: 0.05, green: 0.04, blue: 0.035, alpha: 0.20)
        }
    }

    private static func drawBandedTexture(in ctx: CGContext, size: Int, bands: [(CGFloat, CGFloat, CGFloat, CGFloat)], wave: Bool) {
        // Gas planets and thick cloud worlds are mostly identified by their
        // latitude bands. The optional wave offsets make the bands less rigid.
        let bandHeight = max(6, size / 34)
        var y = 0
        var bandIndex = 0
        while y < size {
            let band = bands[bandIndex % bands.count]
            let height = Int(CGFloat(bandHeight) * CGFloat.random(in: 0.7...1.7))
            let waveOffset = wave ? CGFloat.random(in: -18...18) : 0
            fill(ctx, CGRect(x: waveOffset, y: CGFloat(y), width: CGFloat(size) + abs(waveOffset) * 2, height: CGFloat(height)),
                 red: band.0, green: band.1, blue: band.2, alpha: band.3)
            y += height
            bandIndex += 1
        }
    }

    private static func drawContinents(in ctx: CGContext, size: Int) {
        // Layered green/brown blobs suggest continents without requiring an
        // external Earth map asset.
        for _ in 0..<34 {
            let width = CGFloat.random(in: 55...180)
            let height = CGFloat.random(in: 28...95)
            fillEllipse(ctx, CGRect(x: CGFloat.random(in: 0..<CGFloat(size)), y: CGFloat.random(in: CGFloat(size) * 0.18...CGFloat(size) * 0.82), width: width, height: height),
                        red: CGFloat.random(in: 0.10...0.34),
                        green: CGFloat.random(in: 0.34...0.58),
                        blue: CGFloat.random(in: 0.12...0.20),
                        alpha: 0.86)
        }
        for _ in 0..<18 {
            let width = CGFloat.random(in: 36...120)
            let height = CGFloat.random(in: 20...70)
            fillEllipse(ctx, CGRect(x: CGFloat.random(in: 0..<CGFloat(size)), y: CGFloat.random(in: CGFloat(size) * 0.22...CGFloat(size) * 0.78), width: width, height: height),
                        red: 0.48, green: 0.34, blue: 0.16, alpha: 0.45)
        }
    }

    private static func drawClouds(in ctx: CGContext, size: Int, count: Int, alpha: CGFloat) {
        // Soft white strokes add atmospheric detail to Earth and Venus-like
        // worlds without hiding the surface completely.
        ctx.setLineCap(.round)
        for _ in 0..<count {
            let y = CGFloat.random(in: CGFloat(size) * 0.12...CGFloat(size) * 0.88)
            let x = CGFloat.random(in: 0..<CGFloat(size))
            let length = CGFloat.random(in: 28...160)
            ctx.setStrokeColor(cgColor(red: 1, green: 1, blue: 1, alpha: alpha))
            ctx.setLineWidth(CGFloat.random(in: 2...7))
            ctx.move(to: CGPoint(x: x, y: y))
            ctx.addCurve(to: CGPoint(x: x + length, y: y + CGFloat.random(in: -8...8)),
                         control1: CGPoint(x: x + length * 0.3, y: y + CGFloat.random(in: -14...14)),
                         control2: CGPoint(x: x + length * 0.7, y: y + CGFloat.random(in: -14...14)))
            ctx.strokePath()
        }
    }

    private static func fill(_ ctx: CGContext, _ rect: CGRect, red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat = 1) {
        ctx.setFillColor(cgColor(red: red, green: green, blue: blue, alpha: alpha))
        ctx.fill(rect)
    }

    private static func fillEllipse(_ ctx: CGContext, _ rect: CGRect, red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat = 1) {
        ctx.setFillColor(cgColor(red: red, green: green, blue: blue, alpha: alpha))
        ctx.fillEllipse(in: rect)
    }

    private static func strokeEllipse(_ ctx: CGContext, _ rect: CGRect, red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat = 1) {
        ctx.setStrokeColor(cgColor(red: red, green: green, blue: blue, alpha: alpha))
        ctx.strokeEllipse(in: rect)
    }

    private static func cgColor(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat = 1) -> CGColor {
        CGColor(red: red, green: green, blue: blue, alpha: alpha)
    }

    private static func skyTexture(size: Int, stars: Int) -> Any {
        // Generates the bitmap texture that is mapped onto the inside of the
        // sky sphere. Only the texture stars remain; there are no random 3D
        // star objects inside the solar-system model area.
        #if canImport(UIKit)
        return renderStarsImage_iOS(size: size, starCount: stars, hueShift: 0.04)
        #elseif canImport(AppKit)
        return renderStarsImage_macOS(size: size, starCount: stars, hueShift: 0.04)
        #endif
    }

    private static func bundledNASASkyTexture() -> Any? {
        guard let url = Bundle.main.url(
            forResource: "NASADeepStarMap2020_8K",
            withExtension: "jpg"
        ) else { return nil }

        #if canImport(UIKit)
        return UIImage(contentsOfFile: url.path)
        #elseif canImport(AppKit)
        return NSImage(contentsOf: url)
        #endif
    }

    #if canImport(UIKit)
    // iOS/tvOS texture generator: draws the bitmap used by the spherical
    // skybox when this file is compiled for a UIKit-backed target.
    private static func renderStarsImage_iOS(size: Int, starCount: Int, hueShift: CGFloat) -> UIImage {
        let rect = CGRect(x: 0, y: 0, width: size, height: size)
        let renderer = UIGraphicsImageRenderer(size: rect.size)
        return renderer.image { ctx in
            // Fill the entire texture with one uniform black color. No
            // gradients or nebula bands are drawn, so the skybox color remains
            // consistent no matter where the camera looks.
            ctx.cgContext.setFillColor(UIColor.black.cgColor)
            ctx.cgContext.fill(rect)

            // Scatter many stars with a tiny glowing halo and a bright center.
            // Drawing glow first and the core second makes each star sharper
            // than a simple soft dot while keeping the background pure black.
            let starCountClamped = max(200, starCount)
            for _ in 0..<starCountClamped {
                let x = CGFloat.random(in: 0..<CGFloat(size))
                let y = CGFloat.random(in: 0..<CGFloat(size))
                let coreRadius = CGFloat.random(in: 0.35...1.35)
                let brightness = CGFloat.random(in: 0.78...1.0)
                let alpha = CGFloat.random(in: 0.55...1.0)
                let hue = (0.60 + hueShift + CGFloat.random(in: -0.035...0.05)).truncatingRemainder(dividingBy: 1.0)

                let tint = UIColor(hue: hue,
                                   saturation: CGFloat.random(in: 0.0...0.08),
                                   brightness: brightness,
                                   alpha: alpha)

                let glow = coreRadius * CGFloat.random(in: 3.5...6.5)
                ctx.cgContext.setFillColor(tint.withAlphaComponent(alpha * 0.18).cgColor)
                ctx.cgContext.addEllipse(in: CGRect(x: x - glow / 2, y: y - glow / 2, width: glow, height: glow))
                ctx.cgContext.fillPath()

                ctx.cgContext.setFillColor(tint.cgColor)
                ctx.cgContext.addEllipse(in: CGRect(x: x - coreRadius / 2, y: y - coreRadius / 2, width: coreRadius, height: coreRadius))
                ctx.cgContext.fillPath()

                if CGFloat.random(in: 0...1) < 0.035 {
                    let glint = CGFloat.random(in: 3.5...8.0)
                    ctx.cgContext.setStrokeColor(UIColor.white.withAlphaComponent(alpha * 0.55).cgColor)
                    ctx.cgContext.setLineWidth(0.35)
                    ctx.cgContext.move(to: CGPoint(x: x - glint, y: y))
                    ctx.cgContext.addLine(to: CGPoint(x: x + glint, y: y))
                    ctx.cgContext.move(to: CGPoint(x: x, y: y - glint))
                    ctx.cgContext.addLine(to: CGPoint(x: x, y: y + glint))
                    ctx.cgContext.strokePath()
                }
            }

            // Add occasional brighter stars with longer cross glints so the
            // field reads as starlight rather than uniform speckles.
            for _ in 0..<60 {
                let x = CGFloat.random(in: 0..<CGFloat(size))
                let y = CGFloat.random(in: 0..<CGFloat(size))
                let radius = CGFloat.random(in: 1.2...2.5)
                let glint = CGFloat.random(in: 8...16)
                let alpha: CGFloat = 1.0
                let tint = UIColor(white: 1.0, alpha: alpha)

                ctx.cgContext.setFillColor(tint.cgColor)
                ctx.cgContext.addEllipse(in: CGRect(x: x - radius / 2, y: y - radius / 2, width: radius, height: radius))
                ctx.cgContext.fillPath()

                ctx.cgContext.setStrokeColor(UIColor.white.withAlphaComponent(0.7).cgColor)
                ctx.cgContext.setLineWidth(0.55)
                ctx.cgContext.move(to: CGPoint(x: x - glint, y: y))
                ctx.cgContext.addLine(to: CGPoint(x: x + glint, y: y))
                ctx.cgContext.move(to: CGPoint(x: x, y: y - glint))
                ctx.cgContext.addLine(to: CGPoint(x: x, y: y + glint))
                ctx.cgContext.setStrokeColor(UIColor.white.withAlphaComponent(0.35).cgColor)
                ctx.cgContext.move(to: CGPoint(x: x - glint * 0.55, y: y - glint * 0.55))
                ctx.cgContext.addLine(to: CGPoint(x: x + glint * 0.55, y: y + glint * 0.55))
                ctx.cgContext.move(to: CGPoint(x: x - glint * 0.55, y: y + glint * 0.55))
                ctx.cgContext.addLine(to: CGPoint(x: x + glint * 0.55, y: y - glint * 0.55))
                ctx.cgContext.strokePath()
            }
        }
    }
    #elseif canImport(AppKit)
    // macOS texture generator: draws the bitmap used by the spherical skybox in
    // this project. The returned NSImage is assigned to the sky sphere material.
    private static func renderStarsImage_macOS(size: Int, starCount: Int, hueShift: CGFloat) -> NSImage {
        let img = NSImage(size: NSSize(width: size, height: size))
        img.lockFocus()
        defer { img.unlockFocus() }

        guard let ctx = NSGraphicsContext.current?.cgContext else { return img }

        // Fill the entire texture with one uniform black color. No gradients
        // or nebula bands are drawn, so the skybox color remains consistent no
        // matter where the camera looks.
        ctx.setFillColor(NSColor.black.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))

        // Scatter many stars with a tiny glowing halo and a bright center.
        // Drawing glow first and the core second makes each star sharper than
        // a simple soft dot while keeping the background pure black.
        let starCountClamped = max(200, starCount)
        for _ in 0..<starCountClamped {
            let x = CGFloat.random(in: 0..<CGFloat(size))
            let y = CGFloat.random(in: 0..<CGFloat(size))
            let coreRadius = CGFloat.random(in: 0.35...1.35)
            let brightness = CGFloat.random(in: 0.78...1.0)
            let alpha = CGFloat.random(in: 0.55...1.0)
            let hue = (0.60 + hueShift + CGFloat.random(in: -0.035...0.05)).truncatingRemainder(dividingBy: 1.0)

            let tint = NSColor(hue: hue,
                               saturation: CGFloat.random(in: 0.0...0.08),
                               brightness: brightness,
                               alpha: alpha)

            let glow = coreRadius * CGFloat.random(in: 3.5...6.5)
            ctx.setFillColor(tint.withAlphaComponent(alpha * 0.18).cgColor)
            ctx.addEllipse(in: CGRect(x: x - glow / 2, y: y - glow / 2, width: glow, height: glow))
            ctx.fillPath()

            ctx.setFillColor(tint.cgColor)
            ctx.addEllipse(in: CGRect(x: x - coreRadius / 2, y: y - coreRadius / 2, width: coreRadius, height: coreRadius))
            ctx.fillPath()

            if CGFloat.random(in: 0...1) < 0.035 {
                let glint = CGFloat.random(in: 3.5...8.0)
                ctx.setStrokeColor(NSColor.white.withAlphaComponent(alpha * 0.55).cgColor)
                ctx.setLineWidth(0.35)
                ctx.move(to: CGPoint(x: x - glint, y: y))
                ctx.addLine(to: CGPoint(x: x + glint, y: y))
                ctx.move(to: CGPoint(x: x, y: y - glint))
                ctx.addLine(to: CGPoint(x: x, y: y + glint))
                ctx.strokePath()
            }
        }

        // Add occasional brighter stars with longer cross glints so the field
        // reads as starlight rather than uniform speckles.
        for _ in 0..<60 {
            let x = CGFloat.random(in: 0..<CGFloat(size))
            let y = CGFloat.random(in: 0..<CGFloat(size))
            let radius = CGFloat.random(in: 1.2...2.5)
            let glint = CGFloat.random(in: 8...16)

            ctx.setFillColor(NSColor.white.cgColor)
            ctx.addEllipse(in: CGRect(x: x - radius / 2, y: y - radius / 2, width: radius, height: radius))
            ctx.fillPath()

            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.7).cgColor)
            ctx.setLineWidth(0.55)
            ctx.move(to: CGPoint(x: x - glint, y: y))
            ctx.addLine(to: CGPoint(x: x + glint, y: y))
            ctx.move(to: CGPoint(x: x, y: y - glint))
            ctx.addLine(to: CGPoint(x: x, y: y + glint))
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.35).cgColor)
            ctx.move(to: CGPoint(x: x - glint * 0.55, y: y - glint * 0.55))
            ctx.addLine(to: CGPoint(x: x + glint * 0.55, y: y + glint * 0.55))
            ctx.move(to: CGPoint(x: x - glint * 0.55, y: y + glint * 0.55))
            ctx.addLine(to: CGPoint(x: x + glint * 0.55, y: y - glint * 0.55))
            ctx.strokePath()
        }

        return img
    }
    #endif
}

// MARK: - Editable Variable Line Index
// Current for this revision. Update whenever edits move indexed definitions.
//
// App shell and modes:
// - Solar_System_ModelApp.swift lines 8-11: minimum/default window size and resize policy.
// - Lines 19-25: StarSystem cases.
// - Lines 29-82: SimulationMode mission registration, titles, stores, colors, and alphabetical ordering.
// - Lines 85-157: CameraMovementLimits contains c, 10-radius lock distance, warp/display math, monotonic clock math, and target-relative offset translation.
// - Lines 160-195: one-time ephemeris loading state and retryable preparation.
// - Lines 210-216: cached UTC HUD DateFormatter.
// - Lines 220-235: SwiftUI reset, time, collapsible-panel, modifier, lock, system, mode, and loading state.
// - Lines 304-440: top toolbar, time controls, integer speed/time HUD, pause, reset, and large collapse hit region.
// - Lines 441-526: left lock/modifier panel, circular selectors, lightspeed control, and regular-mode moon-trail control.
// - Lines 527-595: alphabetized mission panel and collapse control.
// - Lines 654-746: Reset, lock-aware warp cap, loading-covered mode transition, and loading/error overlay.
// - Lines 755-763: UTC clock and whole-number speed formatting.
//
// Scene bridge, render clock, and loading:
// - Lines 765-986: iOS SceneKit bridge, modifier/time propagation, and fallback camera controls.
// - Lines 988-1065: macOS bridge construction/update and first-frame ready callback wiring.
// - Lines 1067-1192: InteractiveSCNView camera, synchronized lock state, monotonic clock state, streaming state, tuning, and moon-trail controller.
// - Lines 1270-1335: renderer-frame clock advance, DE442 placement, transform flush, lock follow, rebasing, labels, moon visibility/trails, and coalesced HUD tick.
// - Lines 1354-1398: epoch synchronization and latest-only main-thread clock publication.
//
// Camera movement and lock behavior:
// - Lines 1135-1150: adaptive approach rate and scroll-nudge duration.
// - Lines 1419-1495: synchronized lock changes and target-relative drag orbit.
// - Lines 1499-1592: target-relative locked zoom and warp-aware speed reporting.
// - Lines 1597-1716: continuous keyboard capture, stuck-key reconciliation, and real-time translation.
// - Lines 1727-1835: adaptive nearest-surface speed and simulation-speed HUD reporting.
// - Lines 2420-2464: Solar/catalogued floating-origin rebasing.
// - Lines 2466-2579: ten-radius lock acquisition, follow position, target refresh, and aim.
// - Lines 2581-2602: render-frame marker-color invariant; only the current lock may be red.
// - Lines 2636-2651: locked input changes only the target-relative offset; renderer owns absolute placement.
// - Lines 2653-2711: 500 AU Solar boundary and catalogue-system boundary enforcement.
//
// Labels, fades, and markers:
// - Lines 197-207: typed marker node stores optional authored-size display compensation.
// - Lines 1151-1183: planet/moon/asteroid apparent size, exact per-system fade distances, and fixed 8% surface clearance.
// - Lines 1837-2093: marker visibility, host-relative catalogue fades, distance scaling, camera-up placement, color reconciliation, and belt appearance.
// - Lines 2095-2120: streamed asteroid constant-screen marker sizing.
// - Lines 5320-5375: billboard text creation; normal text is radius * 0.24, while probe text has a true 2.5 km authored height plus apparent-size compensation.
// - Lines 5377-5386: white self-lit marker material.
//
// Lazy moons and absolute trails:
// - Lines 2122-2185: moon preloading/unloading and one-moon-per-tick construction.
// - Lines 2187-2237: moon body/name/orbit fade synchronization.
// - Lines 2752-2757: moon visibility, fade, preload/unload distances, ring segments, and minimum visual radius.
// - Lines 2798-3008: absolute MoonTrailController sampling, visibility scaling, bounded clearing, and safe disable.
// - Lines 3712-3761: editable major-moon physical/orbital catalogue.
// - Lines 5072-5152: lazy moon hierarchy, orbit guide, generated/photographic material, and label construction.
//
// Asteroid/debris belts:
// - Lines 1184-1192: streaming cadence and adjacent-sector count.
// - Lines 2243-2418: all-system belt proximity in each belt's own plane, LOD, incremental sectors, and distant/detail handoff.
// - Lines 2781 and 3010-3089: marker fraction, BeltDefinition, and Solar main/Kuiper definitions.
// - Lines 3438-3448: Epsilon Eridani measured-plane debris definitions.
// - Lines 3598-3602: active-system belt selection.
// - Lines 4505-4895: distant point clouds, deterministic sector generation, shared LOD geometry, and marker creation.
// - Lines 4604-4638: distance-normalized catalogue-belt opacity/size with detailed-layer hiding.
//
// World scale, cameras, and systems:
// - Lines 2746-2757: sky scale, spawn position, AU conversion, 500 AU/35,000 AU render limits, and moon thresholds.
// - Lines 2761-2796: physical spacecraft metadata, common 10 km display diameter, NASA model names, and adaptive near plane.
// - Lines 3091-3448: catalogue structs and Alpha Centauri, Barnard's Star, Sirius, and Epsilon Eridani data.
// - Lines 3594-3702: catalogue lookup, 30,000 AU Alpha Centauri limit, logical origins, floating-origin rebase, and catalogue speed.
// - Lines 3763-3827: camera field of view, near/far planes, and Earth-facing spawn basis.
// - Lines 4897-5009: catalogue scene creation, fixed host-relative orbit guides, labels, and predicted surfaces.
// - Lines 5388-5467: fallback Solar planet radii, spins, tilts, rings, and belt rotation; date placement comes from the ephemeris store.
//
// Offline DE442 and orbit trajectories:
// - HorizonsEphemeris.swift lines 5-113: vector samples/state and cubic Hermite interpolation.
// - HorizonsEphemeris.swift lines 116-343: bundled ephemeris body interpolation plus boundary-anchored osculating fallback.
// - HorizonsEphemeris.swift lines 345-454: compact moon two-body/J2 secular propagation.
// - HorizonsEphemeris.swift lines 515-839: shared store loading, date states, scene positions, trajectories, authoritative coverage, and cache migration.
// - HorizonsEphemeris.swift lines 886-903: 10-day fallback cache policy, route version, Horizons density/range, and request catalogue.
// - HorizonsEphemeris.swift lines 951-1107: optional batched Horizons fetch/parser fallback.
// - HorizonsEphemeris.swift lines 1114-1180: SolarSystemDE442.bin and MoonOrbitAnchors.bin readers.
// - HorizonsEphemeris.swift lines 1202-1231: fallback cache location and ECLIPJ2000-to-SceneKit mapping.
// - Lines 3837-3987: unified date placement for Solar bodies, moons, belts, and mission probe/trail.
// - Lines 4068-4307: DE442 trajectory-ring refresh, one existing rebuild per 0.25 s, date drift rules, and exact-position record.
// - Lines 5188-5235: shared trajectory and absolute moon-trail line/point geometry.
//
// Mission replay data and visuals:
// - VoyagerSPICEEphemeris.swift lines 8-374: generic spacecraft-only pack reader, Hermite interpolation, coverage clamp, speed, completed segments, and attached trail tip.
// - VoyagerSPICEEphemeris.swift lines 466 onward: four mission-store descriptors/resources.
// - Lines 3855-3864: missions remain additive over the complete Solar scene.
// - Lines 3949-3979: active probe placement and progressive trail update.
// - Lines 4401-4503: 10 km probe creation, true 2.5 km authored/apparent planet-sized label, NASA USDZ normalization, and trail geometry.
//
// Textures, materials, lighting, and sky:
// - Lines 4345-4375: bundled NASA sky texture with procedural fallback.
// - Lines 4981-5009: colour-matched catalogue stars and generated unresolved-world materials.
// - Lines 5262-5300: shared material helpers, emissive Sun texture, and planet surface materials.
// - Lines 5302-5318: photographed moon material with deterministic predicted fallback.
// - Lines 5502-5559: Solar System Scope, NASA, and USGS texture maps plus bundle lookup/sampling.
// - Lines 5561-5811: deterministic predicted planet/moon texture generation and cache.
// - Lines 5813-5890: colour-matched stellar texture derived from the Sun map.
// - Lines 6100-6287: bundled NASA sky lookup and procedural starfield fallback.
