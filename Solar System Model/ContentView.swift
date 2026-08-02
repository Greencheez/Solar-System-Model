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

struct ContentView: View {
    // This value is intentionally simple: every click on Reset changes it,
    // which tells the SceneKit bridge to rebuild the scene from its initial
    // camera position, initial skybox position, and fresh planet animations.
    @State private var resetID = 0
    @State private var timeAcceleration: CGFloat = 1
    @State private var isTimePaused = false
    @State private var isLockMenuOpen = true
    @State private var isMissionMenuOpen = true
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
                VStack {
                    HStack(alignment: .top) {
                    // The title overlay confirms what the user is viewing without
                    // interfering with the full-screen SceneKit navigation surface.
                    Text(simulationMode.replayStore != nil ? simulationMode.rawValue : selectedStarSystem.rawValue)
                        .font(.largeTitle).bold()
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.6), radius: 8, x: 0, y: 2)

                    Picker("Star System", selection: $selectedStarSystem) {
                        ForEach(StarSystem.allCases) { system in
                            Text(system.rawValue).tag(system)
                        }
                    }
                    .pickerStyle(.menu)
                    .frame(maxWidth: 190)
                    .disabled(simulationMode.replayStore != nil)
                    .onChange(of: selectedStarSystem) {
                        isSceneReady = false
                        lockedObjectName = nil
                        cameraSpeedAUPerSecond = 0
                    }

                    Spacer()

                    // The reset button is a SwiftUI control layered above the
                    // SceneKit view. It does not directly mutate SceneKit state;
                    // it changes resetID so updateNSView/updateUIView can safely
                    // perform the scene reset on the platform view.
                    HStack(spacing: 10) {
                        Button {
                            timeAcceleration = max(1, timeAcceleration / 10)
                        } label: {
                            Label("Slower", systemImage: "minus")
                        }

                        Text("\(Int(timeAcceleration))x")
                            .font(.headline.monospacedDigit())
                            .foregroundStyle(.white)
                            .frame(minWidth: 86)
                            .shadow(color: .black.opacity(0.65), radius: 5, x: 0, y: 2)

                        Button {
                            timeAcceleration = min(maximumTimeAcceleration, timeAcceleration * 10)
                        } label: {
                            Label("Faster", systemImage: "plus")
                        }

                        Button {
                            isTimePaused.toggle()
                        } label: {
                            Label(
                                isTimePaused ? "Resume" : "Pause",
                                systemImage: isTimePaused ? "play.fill" : "pause.fill"
                            )
                        }

                        Button {
                            isSceneReady = false
                            resetID += 1
                            timeAcceleration = 1
                            isTimePaused = false
                            lockedObjectName = nil
                            cameraSpeedAUPerSecond = 0
                            simulationStartDate = simulationMode.replayStore?.missionStartDate
                                ?? Date()
                            simulationElapsedSeconds = 0
                        } label: {
                            Label("Reset", systemImage: "arrow.counterclockwise")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.black.opacity(0.45))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.55), radius: 6, x: 0, y: 2)
                }
                    Spacer()
                }
                .padding()

                VStack {
                    HStack(spacing: 16) {
                    Text("Speed \(formattedSpeed(cameraSpeedAUPerSecond * StarfieldSceneFactory.kilometersPerAstronomicalUnit)) km/s")
                        .frame(width: 285, alignment: .trailing)
                    Text(formattedSimulationTime)
                        .frame(width: 245, alignment: .leading)
                }
                .font(.headline.monospacedDigit())
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
                .shadow(color: .black.opacity(0.55), radius: 6, x: 0, y: 2)

                    Spacer()
                }
                .padding(.top, 58)

                HStack {
                    VStack(alignment: .leading, spacing: 10) {
                    Button {
                        isLockMenuOpen.toggle()
                    } label: {
                        Label(isLockMenuOpen ? "Hide" : "Objects", systemImage: "sidebar.left")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.black.opacity(0.45))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.55), radius: 6, x: 0, y: 2)

                    if isLockMenuOpen {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(StarfieldSceneFactory.objectNames(
                                for: selectedStarSystem,
                                simulationMode: simulationMode
                            ), id: \.self) { name in
                                Toggle(isOn: Binding(
                                    get: { lockedObjectName == name },
                                    set: { isLocked in
                                        lockedObjectName = isLocked ? name : (lockedObjectName == name ? nil : lockedObjectName)
                                    }
                                )) {
                                    Text(name)
                                        .foregroundStyle(.white)
                                }
                            }
                        }
                        .padding(12)
                        .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
                    .padding()

                    Spacer()
                }

                VStack {
                    Spacer()

                    VStack(alignment: .trailing, spacing: 10) {
                        Button {
                            isMissionMenuOpen.toggle()
                        } label: {
                            Label(
                                isMissionMenuOpen ? "Hide Missions" : "Missions",
                                systemImage: "sidebar.right"
                            )
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.black.opacity(0.45))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.55), radius: 6, x: 0, y: 2)

                        if isMissionMenuOpen {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("Mission Replays")
                                    .font(.headline)
                                    .foregroundStyle(.white)

                                ForEach(
                                    SimulationMode.allCases.filter { $0 != .regular }
                                ) { mission in
                                    Button {
                                        beginModeTransition(
                                            to: simulationMode == mission
                                            ? .regular
                                            : mission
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
                                    .disabled(pendingSimulationMode != nil)
                                    .tint(
                                        simulationMode == mission
                                            ? .blue.opacity(0.8)
                                            : .black.opacity(0.45)
                                    )
                                }
                            }
                            .padding(12)
                            .frame(width: 180)
                            .background(
                                .black.opacity(0.45),
                                in: RoundedRectangle(cornerRadius: 8)
                            )
                        }
                    }
                    .padding(.trailing, 18)

                    Spacer()
                }
                .frame(
                    maxWidth: .infinity,
                    maxHeight: .infinity,
                    alignment: .trailing
                )
                .zIndex(20)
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

    private var maximumTimeAcceleration: CGFloat {
        lockedObjectName == nil ? 1_000_000_000 : 100_000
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
        let formatter = DateFormatter()
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss 'UTC'"
        return formatter.string(from: simulatedDate)
    }

    private func formattedSpeed(_ speed: CGFloat) -> String {
        if speed >= 1 {
            return String(format: "%.3f", Double(speed))
        }
        if speed >= 0.001 {
            return String(format: "%.6f", Double(speed))
        }
        return String(format: "%.9f", Double(speed))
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
        StarfieldSceneFactory.applySimulationTime(
            simulationElapsedSeconds,
            simulationDate: simulationStartDate.addingTimeInterval(simulationElapsedSeconds),
            simulationMode: simulationMode,
            to: uiView.scene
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
        StarfieldSceneFactory.applyTimeAcceleration(factor, to: scene)
    }

    func setTimePaused(_ isPaused: Bool) {
        scene?.isPaused = isPaused
    }

    private func move(by vector: SCNVector3, fast: Bool) {
        guard let cam = navigationCamera else { return }
        let speed: CGFloat = fast ? 2.5 : 1.0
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

        let newX = cam.position.x + dir.x * speed
        let newY = cam.position.y + dir.y * speed
        let newZ = cam.position.z + dir.z * speed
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
            DispatchQueue.main.async {
                cameraSpeedAUPerSecond = speed
            }
        }
        scnView.simulationTickHandler = { elapsedSeconds in
            DispatchQueue.main.async {
                simulationElapsedSeconds = elapsedSeconds
            }
        }
        scnView.resetSimulationIfNeeded(
            resetID: resetID,
            starSystem: starSystem,
            simulationMode: simulationMode
        )
        scnView.applyTimeAcceleration(timeAcceleration)
        scnView.setTimePaused(isTimePaused)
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
        nsView.applySimulationTime(simulationElapsedSeconds, simulationStartDate: simulationStartDate)
        nsView.setLockedObjectName(lockedObjectName)
        nsView.sceneReadyHandler = sceneReady
        nsView.speedUpdateHandler = { speed in
            DispatchQueue.main.async {
                cameraSpeedAUPerSecond = speed
            }
        }
        nsView.simulationTickHandler = { elapsedSeconds in
            DispatchQueue.main.async {
                simulationElapsedSeconds = elapsedSeconds
            }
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
    private var forwardLockTargetName: String?
    private var lockedCameraOffset: SCNVector3?
    private var currentTimeAcceleration: CGFloat = 1
    private var isSimulationTimePaused = false
    private var lastCameraSpeedPosition: SCNVector3?
    private var loadedMoonParentNames: Set<String> = ["Earth"]
    private var moonParentsBeingPreloaded = Set<String>()
    private var pendingMoonLoads: [(parentName: String, moonName: String)] = []
    private var currentSimulationElapsedSeconds: TimeInterval = 0
    private var currentSimulationStartDate = Date()
    // SwiftUI mirrors elapsed time for the HUD, but SceneKit is the clock
    // owner. Only a changed epoch (reset) may write time back into the view.
    private var lastSynchronizedSimulationStartDate: Date?
    private var lastRendererTime: TimeInterval?
    private var activeBeltSectorRoots: [String: SCNNode] = [:]
    private var activeBeltDetailLevels: [String: Bool] = [:]
    private var lastBeltStreamingUpdate = Date.distantPast
    private var shouldOrientCameraTowardEarthOnSpawn = false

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
        static let markerClickStandoffMultiplier: CGFloat = 30
        static let minimumMarkerClickStandoff: CGFloat = 0.002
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
        lastRendererTime = nil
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
        guard let previousRendererTime = lastRendererTime else {
            lastRendererTime = time
            return
        }

        let rawDeltaTime = max(time - previousRendererTime, 0)
        lastRendererTime = time
        if !isSimulationTimePaused {
            currentSimulationElapsedSeconds += rawDeltaTime * Double(currentTimeAcceleration)
        }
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
        }
        simulationTickHandler?(currentSimulationElapsedSeconds)
    }

    func applyTimeAcceleration(_ factor: CGFloat) {
        currentTimeAcceleration = min(max(factor, 1), 1_000_000_000)
        StarfieldSceneFactory.applyTimeAcceleration(currentTimeAcceleration, to: scene)
    }

    func setTimePaused(_ isPaused: Bool) {
        isSimulationTimePaused = isPaused
    }

    func applySimulationTime(_ elapsedSeconds: TimeInterval, simulationStartDate: Date) {
        guard lastSynchronizedSimulationStartDate != simulationStartDate else { return }
        lastSynchronizedSimulationStartDate = simulationStartDate
        currentSimulationElapsedSeconds = elapsedSeconds
        currentSimulationStartDate = simulationStartDate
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
        guard forwardLockTargetName != objectName else {
            if objectName == nil {
                resetAllMarkerColors()
            }
            return
        }

        // Reset every marker on a lock-state transition. This is deliberately
        // broader than resetting only the previous lookup: a marker can move
        // through a rebuilt/rebased hierarchy between SwiftUI updates, which
        // previously allowed Saturn's old red material state to survive.
        resetAllMarkerColors()

        guard let objectName else {
            forwardLockTargetName = nil
            lockedCameraOffset = nil
            return
        }

        lockCamera(to: objectName)
    }

    private func resetAllMarkerColors() {
        scene?.rootNode.enumerateChildNodes { [weak self] node, _ in
            guard node.name?.hasSuffix(" Distance Marker") == true else { return }
            self?.updateMarkerColor(node, locked: false)
        }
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

        if let targetName = forwardLockTargetName,
           let offset = lockedCameraOffset,
           let target = lockedTarget(named: targetName, from: cam.presentation.position) {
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
            let proposedPosition = SCNVector3(
                target.position.x + sin(azimuth) * horizontalRadius,
                target.position.y + sin(elevation) * radius,
                target.position.z + cos(azimuth) * horizontalRadius
            )
            let constrainedPosition = constrainedCameraPosition(proposedPosition)
            lockedCameraOffset = SCNVector3(
                constrainedPosition.x - target.position.x,
                constrainedPosition.y - target.position.y,
                constrainedPosition.z - target.position.z
            )
            cam.position = constrainedPosition
            updateLockedCameraAim()
            StarfieldSceneFactory.moveSkySphere(in: scene, to: cam.position)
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
           let target = lockedTarget(named: targetName, from: cam.presentation.position) {
            // Locked zoom changes the target-relative standoff directly. The
            // previous nearest-surface speed becomes extremely small for the
            // tiny Voyager placeholder, making scroll movement imperceptible.
            let offset = SCNVector3(
                cam.position.x - target.position.x,
                cam.position.y - target.position.y,
                cam.position.z - target.position.z
            )
            let currentDistance = max(
                sqrt(offset.x * offset.x + offset.y * offset.y + offset.z * offset.z),
                target.radius * 2.2
            )
            let zoomFactor: CGFloat = event.scrollingDeltaY > 0 ? 0.84 : 1.19
            let minimumDistance = max(target.radius * 2.2, 0.0000066)
            let nextDistance = min(max(currentDistance * zoomFactor, minimumDistance), 500)
            let offsetDirection = normalized(offset)
            let safeDirection = isZero(offsetDirection)
                ? SCNVector3(0, 0, 1)
                : offsetDirection

            lockedCameraOffset = SCNVector3(
                safeDirection.x * nextDistance,
                safeDirection.y * nextDistance,
                safeDirection.z * nextDistance
            )
            updateLockedCameraPosition()
            updateLockedCameraAim()
            publishCameraSpeed(
                abs(nextDistance - currentDistance) /
                    CGFloat(CameraSpeedTuning.scrollNudgeSeconds)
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
        publishCameraSpeed(speed)
        move(inWorldDirection: worldDirection, distance: speed * CGFloat(CameraSpeedTuning.scrollNudgeSeconds))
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
        publishCameraSpeed(speed)
        if forwardLockTargetName != nil {
            moveLockedCamera(
                inWorldDirection: worldDirection,
                distance: speed * deltaTime
            )
        } else {
            move(inWorldDirection: worldDirection, distance: speed * deltaTime)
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
        // asymptotically and becomes easier to control. Planet orbital speed,
        // lock state, time acceleration, and modifier keys are deliberately not
        // added here; camera speed comes only from nearest-object distance.
        return speedForSurfaceDistance(distanceToNearestSolarSystemSurface(from: cameraPosition))
    }

    private func speedForSurfaceDistance(_ surfaceDistance: CGFloat) -> CGFloat {
        return max(0, surfaceDistance) *
            CameraSpeedTuning.asymptoticApproachRatePerSecond
    }

    private func publishCameraSpeed(_ speed: CGFloat) {
        speedUpdateHandler?(speed)
    }

    private func publishActualCameraSpeed(from previousCameraPosition: SCNVector3?, over deltaTime: TimeInterval) {
        guard let cam = navigationCamera else { return }
        let currentCameraPosition = cam.presentation.position
        defer { lastCameraSpeedPosition = currentCameraPosition }

        if pressedKeys.isEmpty, let targetName = forwardLockTargetName {
            let replaySpeed = currentSimulationMode.replayStore?
                .sceneSpeedAUPerSecond(
                    for: targetName,
                    date: currentSimulationDate
                )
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

        publishCameraSpeed(distanceBetween(previousCameraPosition, currentCameraPosition) / CGFloat(deltaTime))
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
            let distance = max(distanceBetween(renderedCameraPosition, bodyPosition), 0.001)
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
            let markerScale = distance * markerScalePerDistance / max(object.radius, 0.0000000001)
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
            updateMarkerColor(markerNode, locked: forwardLockTargetName == object.nodeName)
        }

        SCNTransaction.commit()

        if let currentStarSystem, currentStarSystem != .solarSystem {
            StarfieldSceneFactory.updateCataloguedBeltAppearance(
                for: currentStarSystem,
                cameraPosition: renderedCameraPosition,
                in: scene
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
            currentStarSystem == .solarSystem,
            let scene
        else { return }
        lastBeltStreamingUpdate = now

        guard let solarSystem = scene.rootNode.childNode(
            withName: "Centered Solar System Model",
            recursively: true
        ) else { return }
        // Streaming sectors are selected in heliocentric coordinates even
        // though the rendered scene may have been rebased around the camera.
        let heliocentricCameraPosition = solarSystem.convertPosition(
            cameraPosition,
            from: scene.rootNode
        )
        let heliocentricCameraDistance = sqrt(
            heliocentricCameraPosition.x * heliocentricCameraPosition.x +
                heliocentricCameraPosition.y * heliocentricCameraPosition.y +
                heliocentricCameraPosition.z * heliocentricCameraPosition.z
        )

        var desiredSectorKeys = Set<String>()
        var firstMissingSector: (definition: StarfieldSceneFactory.BeltDefinition, index: Int, key: String)?
        var detailedBeltIDs = Set<String>()

        for definition in StarfieldSceneFactory.beltDefinitions {
            let radialDistance = sqrt(
                heliocentricCameraPosition.x * heliocentricCameraPosition.x +
                    heliocentricCameraPosition.z * heliocentricCameraPosition.z
            )
            let radialDistanceToBand: CGFloat
            if radialDistance < definition.innerRadius {
                radialDistanceToBand = definition.innerRadius - radialDistance
            } else if radialDistance > definition.outerRadius {
                radialDistanceToBand = radialDistance - definition.outerRadius
            } else {
                radialDistanceToBand = 0
            }
            let verticalDistanceToBand = max(abs(heliocentricCameraPosition.y) - definition.verticalHalfThickness, 0)
            let distanceToBelt = sqrt(
                radialDistanceToBand * radialDistanceToBand +
                    verticalDistanceToBand * verticalDistanceToBand
            )

            guard distanceToBelt <= definition.detailLoadDistance else {
                activeBeltDetailLevels.removeValue(forKey: definition.id)
                continue
            }
            detailedBeltIDs.insert(definition.id)

            let rawAngle = atan2(heliocentricCameraPosition.z, heliocentricCameraPosition.x)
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
            solarSystem
                .childNode(
                    withName: "\(missing.definition.id) Rotation Root",
                    recursively: false
                )?
                .addChildNode(root)
            activeBeltSectorRoots[missing.key] = root
        }

        // Once detailed objects begin rendering, remove the point-cloud version
        // of that belt so the two representations never visually overlap.
        for definition in StarfieldSceneFactory.beltDefinitions {
            let hasLoadedDetailedSector = activeBeltSectorRoots.keys.contains {
                $0.hasPrefix("\(definition.id)-")
            }
            StarfieldSceneFactory.updateDistantBeltAppearance(
                !detailedBeltIDs.contains(definition.id) || !hasLoadedDetailedSector,
                definition: definition,
                heliocentricCameraDistance: heliocentricCameraDistance,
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

        let standoff = max(
            target.radius * CameraSpeedTuning.markerClickStandoffMultiplier,
            CameraSpeedTuning.minimumMarkerClickStandoff
        )
        let retreatDirection = normalized(SCNVector3(
            cam.presentation.position.x - target.position.x,
            cam.presentation.position.y - target.position.y,
            cam.presentation.position.z - target.position.z
        ))
        let safeRetreatDirection = isZero(retreatDirection) ? SCNVector3(0, 0, 1) : retreatDirection

        cam.position = SCNVector3(
            target.position.x + safeRetreatDirection.x * standoff,
            target.position.y + safeRetreatDirection.y * standoff,
            target.position.z + safeRetreatDirection.z * standoff
        )
        forwardLockTargetName = targetName
        lockedCameraOffset = SCNVector3(
            cam.position.x - target.position.x,
            cam.position.y - target.position.y,
            cam.position.z - target.position.z
        )
        if let markerNode = scene?.rootNode.childNode(withName: "\(targetName) Distance Marker", recursively: true) {
            updateMarkerColor(markerNode, locked: true)
        }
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
            let targetName = forwardLockTargetName,
            let offset = lockedCameraOffset,
            let cam = navigationCamera,
            let target = lockedTarget(named: targetName, from: cam.presentation.position)
        else { return }

        // Update the persistent target-relative offset directly. Moving the
        // node first and deriving the offset afterward allowed the renderer's
        // follow pass to restore the previous offset between those operations.
        let proposedPosition = SCNVector3(
            target.position.x + offset.x + direction.x * distance,
            target.position.y + offset.y + direction.y * distance,
            target.position.z + offset.z + direction.z * distance
        )
        let constrainedPosition = constrainedCameraPosition(proposedPosition)
        lockedCameraOffset = SCNVector3(
            constrainedPosition.x - target.position.x,
            constrainedPosition.y - target.position.y,
            constrainedPosition.z - target.position.z
        )
        cam.position = constrainedPosition
        StarfieldSceneFactory.moveSkySphere(in: scene, to: cam.position)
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
    static let missionSpacecraftRenderedRadius: CGFloat = 0.000003
    private static let skySphereNodeName = "Spherical Star Skybox"
    private static let astronomicalUnitScale: CGFloat = 1
    private static let sunRadius: CGFloat = 0.00465047
    // NASA's adopted photospheric rotation at roughly 16° solar latitude.
    // The Sun rotates differentially (about 25 days at the equator and about
    // 36 at the poles), so a rigid SceneKit sphere uses the 25.4-day standard.
    private static let sunRotationDuration: TimeInterval = days(25.4)
    static let asteroidMarkerRadiusFraction: CGFloat = 0.03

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
            BeltDefinition(id: "Epsilon Eridani Inner Belt", innerRadius: 2.5, outerRadius: 3.5, verticalHalfThickness: 0.12, distantPointCount: 4_200, sectorCount: 72, detailedAsteroidsPerSector: 0, detailLoadDistance: 0, highDetailDistance: 0, minimumRenderedRadius: 0, maximumRenderedRadius: 0, seed: 0xE251_0003, color: (0.67, 0.57, 0.43), inclination: degrees(33.7), longitudeOfAscendingNode: degrees(-1.1), centralMassSolar: 0.82),
            BeltDefinition(id: "Epsilon Eridani Intermediate Belt", innerRadius: 18, outerRadius: 22, verticalHalfThickness: 0.65, distantPointCount: 5_500, sectorCount: 72, detailedAsteroidsPerSector: 0, detailLoadDistance: 0, highDetailDistance: 0, minimumRenderedRadius: 0, maximumRenderedRadius: 0, seed: 0xE251_0020, color: (0.58, 0.57, 0.54), inclination: degrees(33.7), longitudeOfAscendingNode: degrees(-1.1), centralMassSolar: 0.82),
            // ALMA's complete-disc fit places the cold belt at 69.6 AU with a
            // 10.5 AU FWHM. The radial limits below are those half-maximum
            // edges; all three rendered debris components use the measured
            // outer-disc plane because the warm belts are unresolved.
            BeltDefinition(id: "Epsilon Eridani Outer Comet Ring", innerRadius: 64.35, outerRadius: 74.85, verticalHalfThickness: 3.5, distantPointCount: 11_000, sectorCount: 96, detailedAsteroidsPerSector: 0, detailLoadDistance: 0, highDetailDistance: 0, minimumRenderedRadius: 0, maximumRenderedRadius: 0, seed: 0xE251_0090, color: (0.58, 0.64, 0.70), inclination: degrees(33.7), longitudeOfAscendingNode: degrees(-1.1), centralMassSolar: 0.82),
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
            if let spacecraftName = SimulationMode.allCases
                .compactMap(\.spacecraftName)
                .first(where: {
                    scene.rootNode.childNode(withName: $0, recursively: true) != nil
                }) {
                objects.append(NavigationObject(
                    nodeName: spacecraftName,
                    radius: missionSpacecraftRenderedRadius,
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
        PlanetMoon(parentName: "Jupiter", name: "Amalthea", radius: au(83.5), orbitRadius: au(181_400), orbitDuration: days(0.49818), rotationDuration: days(0.49818), orbitTilt: SCNVector3(degrees(0.37), degrees(3), degrees(-3)), axialTilt: 0),
        PlanetMoon(parentName: "Jupiter", name: "Thebe", radius: au(49.3), orbitRadius: au(221_900), orbitDuration: days(0.67454), rotationDuration: days(0.67454), orbitTilt: SCNVector3(degrees(1.08), degrees(-6), degrees(1)), axialTilt: 0),
        PlanetMoon(parentName: "Jupiter", name: "Io", radius: au(1_821.6), orbitRadius: au(421_700), orbitDuration: days(1.76914), rotationDuration: days(1.76914), orbitTilt: SCNVector3(degrees(0.04), degrees(2), degrees(-1)), axialTilt: 0),
        PlanetMoon(parentName: "Jupiter", name: "Europa", radius: au(1_560.8), orbitRadius: au(671_100), orbitDuration: days(3.55118), rotationDuration: days(3.55118), orbitTilt: SCNVector3(degrees(0.47), degrees(-3), degrees(2)), axialTilt: 0),
        PlanetMoon(parentName: "Jupiter", name: "Ganymede", radius: au(2_634.1), orbitRadius: au(1_070_400), orbitDuration: days(7.15455), rotationDuration: days(7.15455), orbitTilt: SCNVector3(degrees(0.20), degrees(5), degrees(-4)), axialTilt: 0),
        PlanetMoon(parentName: "Jupiter", name: "Callisto", radius: au(2_410.3), orbitRadius: au(1_882_700), orbitDuration: days(16.68902), rotationDuration: days(16.68902), orbitTilt: SCNVector3(degrees(0.28), degrees(-6), degrees(3)), axialTilt: 0),
        PlanetMoon(parentName: "Jupiter", name: "Himalia", radius: au(85.0), orbitRadius: au(11_460_000), orbitDuration: days(250.56), rotationDuration: days(0.4), orbitTilt: SCNVector3(degrees(27.5), degrees(3), degrees(-6)), axialTilt: 0),
        PlanetMoon(parentName: "Jupiter", name: "Elara", radius: au(43.0), orbitRadius: au(11_740_000), orbitDuration: days(259.64), rotationDuration: days(0.5), orbitTilt: SCNVector3(degrees(28.2), degrees(-5), degrees(4)), axialTilt: 0),
        PlanetMoon(parentName: "Jupiter", name: "Pasiphae", radius: au(30.0), orbitRadius: au(23_624_000), orbitDuration: days(743.63), rotationDuration: days(0.4), orbitTilt: SCNVector3(degrees(151.4), degrees(7), degrees(-5)), axialTilt: 0),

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
        PlanetMoon(parentName: "Neptune", name: "Nereid", radius: au(170.0), orbitRadius: au(5_513_400), orbitDuration: days(360.13), rotationDuration: days(0.48), orbitTilt: SCNVector3(degrees(7.23), degrees(8), degrees(-6)), axialTilt: 0)
    ]

    static func makeCameraNode() -> SCNNode {
        // The reset flow and initial scene setup both use this same camera
        // builder so the starting viewpoint is always identical.
        let cameraNode = SCNNode()
        cameraNode.camera = SCNCamera()
        cameraNode.camera?.fieldOfView = 70
        cameraNode.camera?.zNear = 0.000001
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

            let ephemerisPosition = simulationMode.replayStore?
                .scenePosition(for: planet.name, date: simulationDate)
                ?? SolarSystemEphemerisStore.shared.scenePosition(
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
            let parentPosition = simulationMode.replayStore?
                .scenePosition(for: moon.parentName, date: simulationDate)
                ?? SolarSystemEphemerisStore.shared.scenePosition(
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
            let moonPosition: SCNVector3? = if let replayStore = simulationMode.replayStore {
                // Use replay SPICE wherever it is present. The compact Voyager
                // packs contain Earth's Moon but not every planetary
                // satellite, so retain the normal calculated ephemeris as the
                // fallback instead of removing those moons from the scene.
                replayStore.scenePosition(
                    for: moon.name,
                    date: simulationDate,
                    relativeTo: moon.parentName
                ) ?? regularEphemerisPosition
            } else {
                regularEphemerisPosition
            }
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
            if let tipStart = replayStore.trailTipStartPosition(at: simulationDate) {
                scene.rootNode
                    .childNode(withName: "\(spacecraftName) Trail Tip", recursively: true)?
                    .geometry = trajectoryGeometry(
                        positions: [tipStart, spacecraftPosition],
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
        for planet in Planet.modelPlanets {
            let trajectoryName = "\(planet.name) Ephemeris Trajectory"
            if solarSystem.childNode(withName: trajectoryName, recursively: false) == nil {
                let positions = SolarSystemEphemerisStore.shared.orbitRingPositions(
                    for: planet.name,
                    sampleCount: 1_024
                )
                guard positions.count >= 2 else { continue }

                upsertTrajectoryNode(
                    named: trajectoryName,
                    positions: positions,
                    color: planet.orbitColor,
                    initialOpacity: 1,
                    in: solarSystem
                )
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

            if let replayStore = simulationMode.replayStore {
                let replayPositions = replayStore.orbitRingPositions(
                    for: moon.name,
                    relativeTo: moon.parentName,
                    date: simulationDate,
                    sampleCount: 512
                )
                if replayPositions.count >= 2 {
                    // Reconstruct historical moon guides periodically from the
                    // same SPICE state used to place the moon. Six-hour buckets
                    // follow slow orbital-plane evolution without rebuilding a
                    // 512-segment geometry on every rendered frame.
                    let revision = Int(floor(simulationDate.timeIntervalSince1970 / 21_600))
                    let trajectoryNode = moonOrbitAnchor.childNode(
                        withName: moonTrajectoryName,
                        recursively: false
                    )
                    let revisionName = "Replay Orbit Revision \(revision)"
                    if trajectoryNode?.geometry?.name != revisionName {
                        upsertTrajectoryNode(
                            named: moonTrajectoryName,
                            positions: replayPositions,
                            color: sceneColor(white: 0.72, alpha: 0.75),
                            initialOpacity: 0,
                            in: moonOrbitAnchor
                        )
                        moonOrbitAnchor.childNode(
                            withName: moonTrajectoryName,
                            recursively: false
                        )?.geometry?.name = revisionName
                    }
                    continue
                }
            }

            guard moonOrbitAnchor.childNode(withName: moonTrajectoryName, recursively: false) == nil else { continue }

            let moonPositions = SolarSystemEphemerisStore.shared.orbitRingPositions(
                for: moon.name,
                sampleCount: 512
            )
            guard moonPositions.count >= 2 else { continue }

            upsertTrajectoryNode(
                named: moonTrajectoryName,
                positions: moonPositions,
                color: sceneColor(white: 0.72, alpha: 0.75),
                initialOpacity: 0,
                in: moonOrbitAnchor
            )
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
            let trajectoryNode = SCNNode(geometry: trajectoryGeometry(positions: positions, color: color))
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

        let geometry = SCNSphere(radius: missionSpacecraftRenderedRadius)
        geometry.segmentCount = 32
        geometry.firstMaterial = material(
            diffuse: sceneColor(red: 0.86, green: 0.90, blue: 0.96),
            emission: sceneColor(
                red: simulationMode.trailColor.red * 0.45,
                green: simulationMode.trailColor.green * 0.45,
                blue: simulationMode.trailColor.blue * 0.45
            )
        )

        let probe = SCNNode(geometry: geometry)
        probe.name = spacecraftName
        probe.opacity = 0
        solarSystem.addChildNode(probe)
        addDistanceMarker(
            named: spacecraftName,
            radius: missionSpacecraftRenderedRadius,
            to: probe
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
        solarSystem.addChildNode(trailTip)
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
        in scene: SCNScene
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
                true,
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
            geometry.firstMaterial = cataloguedPlanetMaterial(color: planet.color)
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
        let value = sceneColor(red: color.red, green: color.green, blue: color.blue)
        let material = SCNMaterial()
        material.diffuse.contents = value
        material.emission.contents = value
        material.lightingModel = .constant
        return material
    }

    private static func cataloguedPlanetMaterial(
        color: (red: CGFloat, green: CGFloat, blue: CGFloat)
    ) -> SCNMaterial {
        let material = SCNMaterial()
        material.diffuse.contents = sceneColor(
            red: color.red,
            green: color.green,
            blue: color.blue
        )
        material.specular.contents = sceneColor(white: 0.18)
        material.shininess = 0.25
        return material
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
        moonGeometry.firstMaterial = moonSurfaceMaterial()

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
        // The Sun uses a procedural texture with mottled granulation instead
        // of a flat orange material, plus emission so it reads as self-lit.
        let material = SCNMaterial()
        let texture = bodyTexture(named: "Sun", size: 1024)
        material.diffuse.contents = texture
        material.emission.contents = texture
        material.specular.contents = sceneColor(white: 0.08)
        material.shininess = 0.15
        return material
    }

    private static func planetSurfaceMaterial(for planet: Planet) -> SCNMaterial {
        // Each planet receives a generated texture matched to its broad real
        // appearance: rocky craters, cloud bands, oceans/continents, ice giants,
        // and gas-giant stripes. This keeps the project self-contained while
        // making the planets more recognizable than plain colored spheres.
        let material = SCNMaterial()
        material.diffuse.contents = bodyTexture(named: planet.name, size: 1024)
        material.emission.contents = planet.emissionColor
        material.specular.contents = planet.specularColor
        material.shininess = planet.shininess
        return material
    }

    private static let sharedMoonSurfaceMaterial: SCNMaterial = {
        // All moons share one immutable cratered material. Previously every
        // lazy moon generated its own 1024-pixel procedural texture at the
        // visibility threshold, which was the largest source of frame stalls.
        let material = SCNMaterial()
        material.diffuse.contents = bodyTexture(named: "Moon", size: 512)
        material.specular.contents = sceneColor(white: 0.08)
        material.shininess = 0.12
        return material
    }()

    private static func moonSurfaceMaterial() -> SCNMaterial {
        sharedMoonSurfaceMaterial
    }

    private static func addDistanceMarker(named name: String, radius: CGFloat, to bodyNode: SCNNode) {
        // Markers share the body's positional parent but are not children of
        // the rotating body itself. This keeps axial rotation—especially the
        // deliberately fast Sun rotation—from moving the label attachment.
        guard let markerParent = bodyNode.parent else { return }
        let markerRoot = SCNNode()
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
        let textScale = radius * 0.24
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

    private static func bodyTexture(named name: String, size: Int) -> Any {
        // Generates equirectangular-style procedural body textures. The
        // textures are not photographic maps, but they encode recognizable
        // real features: Earth's oceans/clouds, Mars polar caps, Jupiter's
        // bands and storm, Saturn's muted stripes, and cratered rocky worlds.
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
// Update this section whenever code edits move the important variables above.
//
// App window:
// - Solar_System_ModelApp.swift line 8: ContentView minimum frame keeps the window landscape.
// - Solar_System_ModelApp.swift line 10: defaultSize sets the starting landscape window size.
// - Solar_System_ModelApp.swift line 11: windowResizability uses the content minimum size.
//
// Star-system selection and SwiftUI controls:
// - Lines 19-25: StarSystem lists Solar System, Alpha Centauri, Barnard's Star, Sirius, and Epsilon Eridani.
// - Line 39: simulationStartDate captures the real current time at launch or Reset.
// - Line 40: selectedStarSystem controls which independent scene is active at launch.
// - Line 49: StarfieldSceneView receives the current simulation epoch for ephemeris placement.
// - Line 66: the star-system Picker builds the destination dropdown.
// - Line 73: changing systems clears the previous lock and displayed camera speed.
// - Line 86: the Slower button divides the current time speed by 10.
// - Line 98: the Faster button multiplies time speed by 10 and caps it at 1_000_000_000.
// - Line 108: Reset captures Date() so the clock and planet positions return to the actual current time.
// - Line 124: the speed HUD converts AU/s into km/s for display.
// - Line 125: the simulation-time HUD displays the continuously updated UTC clock.
// - Line 152: objectNames(for:) selects the lock-menu contents for the active system.
// - Line 176: formattedSimulationTime controls the clock display format.
// - Line 184: formattedSpeed controls the speed number precision.
// - Lines 352 and 377: simulationTickHandler passes real frame time back into SwiftUI.
// - Line 637: the movement timer advances the simulation clock every display tick.
//
// Camera movement and lock behavior:
// - Line 405: loadedMoonParentNames tracks fully loaded lazy moon systems.
// - Lines 406-408: moonParentsBeingPreloaded, pendingMoonLoads, and currentSimulationElapsedSeconds manage lazy moon creation.
// - Line 425: asymptoticApproachRatePerSecond controls WASD speed from nearest-object distance.
// - Line 426: scrollNudgeSeconds controls how far each scroll-wheel nudge moves.
// - Line 427: markerClickStandoffMultiplier controls lock-on distance as a multiple of object radius.
// - Line 428: minimumMarkerClickStandoff is the minimum lock-on distance from tiny objects.
//
// Labels and markers:
// - Line 436: planetMarkerScalePerDistance controls the constant on-screen size of star and planet names.
// - Line 437: moonMarkerScalePerDistance controls the smaller constant on-screen size of moon names.
// - Line 438: asteroidMarkerScreenRadiusPerDistance controls the tiny constant on-screen size of detailed asteroid markers.
// - Line 768: updateDistanceMarkers handles visibility, screen-size compensation, and lock color.
// - Lines 794-796: isMoon selects the moon or planet label-size factor.
// - Lines 805-829: updateDetailedAsteroidMarkers keeps streamed asteroid markers constant in screen size.
// - Line 2241: marker text scaling remains relative to the object's real radius.
//
// Smooth moon-system loading:
// - Line 832: updateLoadedSatelliteSystems starts early loading and delayed unloading.
// - Lines 844-846: satellitePreloadDistance and satelliteUnloadDistance control lazy loading.
// - Line 868: processNextPendingMoonLoad limits construction to one moon per frame.
// - Line 892: updateSatelliteOrbitVisibility fades loaded moon systems and always keeps the legacy Moon ring hidden.
//
// Asteroid and Kuiper belt streaming:
// - Lines 409-411: activeBeltSectorRoots, detail levels, and update time track only nearby sectors.
// - Line 446: updateInterval controls how often camera-to-belt proximity is recalculated.
// - Line 447: neighboringSectorCount controls how many sectors beside the camera are loaded.
// - Lines 724-752: rendered detailed asteroids contribute to nearest-surface camera speed.
// - Line 941: updateAsteroidBeltStreamingIfNeeded contains the proximity and sector-streaming logic.
// - Line 972: detailLoadDistance decides when detailed asteroid sectors begin loading.
// - Line 983: highDetailDistance decides when streamed asteroids switch to smoother geometry.
// - Lines 1007-1013: obsolete sectors are removed immediately when no longer near the camera.
// - Lines 1017-1026: at most one missing deterministic sector is created per streaming update.
// - Lines 1028-1039: the distant point cloud hides after its detailed sectors are ready.
//
// World scale, camera, and animation:
// - Line 1252: starfieldSideLength controls the overall skybox diameter basis.
// - Line 1254: cameraSpawnPosition controls the starting camera position.
// - Line 1255: kilometersPerAstronomicalUnit converts AU/s and kilometer data into simulation units.
// - Lines 1256-1259: moon visibility, fade, preload, and unload distances.
// - Line 1260: moonOrbitSegmentCount controls lazy moon orbit-ring smoothness and cost.
// - Line 1261: minimumRenderedMoonRadius controls the smallest rendered moon body.
// - Line 1263: astronomicalUnitScale defines the AU-to-simulation-unit scale.
// - Line 1264: sunRadius controls the Sun and placeholder-star radius.
// - Line 1265: sunRotationDuration controls how quickly the Sun rotates.
// - Lines 1521-1523: camera fieldOfView, zNear, and zFar control the lens and clipping.
//
// Ephemeris cache, refresh, and placement:
// - HorizonsEphemeris.swift lines 4-128: EphemerisSample, BodyEphemeris, and EphemerisState store JPL vector states.
// - HorizonsEphemeris.swift lines 130-180: SolarSystemEphemerisCache stores routeVersion and invalidates stale route caches.
// - HorizonsEphemeris.swift lines 198-226: state and scenePosition resolve absolute and center-relative body locations.
// - HorizonsEphemeris.swift lines 228-261: trajectoryPositions down-samples full-orbit route samples, including Earth-relative Moon routes.
// - HorizonsEphemeris.swift line 281: refreshInterval controls the 10-day automatic Horizons refresh cadence.
// - HorizonsEphemeris.swift line 282: routeVersion forces a fresh API route cache when trajectory semantics change.
// - HorizonsEphemeris.swift lines 284-286: stepHours, lookBackDays, and lookAheadYears control prediction cache density and range.
// - HorizonsEphemeris.swift lines 296-306: bodyRequests lists Horizons body IDs, center IDs, full-orbit durations, and route sample steps.
// - HorizonsEphemeris.swift lines 308-349: fetchCache fetches dense prediction samples and coarser full-orbit route samples.
// - HorizonsEphemeris.swift lines 351-382: fetchSamples defines the Horizons VECTORS API parameters.
// - HorizonsEphemeris.swift lines 384-412: parseSamples reads the CSV rows between $$SOE and $$EOE.
// - HorizonsEphemeris.swift lines 432-442: cacheURL controls where the local ephemeris cache is stored.
// - HorizonsEphemeris.swift lines 457-459: scenePosition maps Horizons ecliptic AU coordinates into SceneKit axes.
// - project.pbxproj lines 399 and 430: ENABLE_OUTGOING_NETWORK_CONNECTIONS grants sandboxed JPL API access.
//
// Time and orbital placement:
// - Line 1536: applySimulationTime places bodies from cached Horizons ephemerides without restoring legacy planet orbits.
// - Line 1540: hideLegacySolarSystemOrbitRings prevents the old circular guides from reappearing.
// - Line 1566: the Moon ephemeris orbit anchor follows Earth's current Horizons position without inheriting Earth spin.
// - Line 1597: updateEphemerisTrajectories creates sampled real-route guide lines for planets and the Moon.
// - Lines 1618-1635: the Moon guide line is generated from Moon samples relative to Earth.
// - Lines 1640-1661: upsertTrajectoryNode replaces stale trajectory geometry after a Horizons cache refresh.
// - Line 2038: addPlanet creates the planet transform scaffold without any legacy circular orbit ring.
// - Line 2185: trajectoryGeometry builds line geometry from cached ephemeris route samples.
//
// Belt definitions and deterministic generation:
// - Line 1266: asteroidMarkerRadiusFraction controls the marker's authored size relative to an asteroid.
// - Lines 1277-1294: BeltDefinition lists every adjustable generation property.
// - Lines 1297-1328: beltDefinitions controls the main belt and Kuiper belt ranges, density, sector count, detail distances, rendered sizes, seeds, and colors.
// - Line 1330: DeterministicRandom is the repeatable generator; changing a belt seed changes its arrangement.
// - Line 1751: addMinorBodyBelts adds one distant point-cloud node per belt.
// - Line 1763: setDistantBeltVisible swaps the point cloud with detailed sectors.
// - Line 1776: distantBeltGeometryCache prevents rebuilding the thousands of distant points after Reset.
// - Line 1778: distantBeltGeometry generates the single-draw far representation.
// - Line 1823: makeDetailedAsteroidSector regenerates nearby unlabeled asteroids from sector seeds.
// - Line 1895: setDetailedAsteroidGeometry switches loaded sectors between low and high detail.
// - Line 1912: detailedAsteroidReferences exposes active bodies and markers without scene-tree searches.
// - Line 1930: makeAsteroidVisualMarker creates the tiny unlabeled white marker.
// - Line 1948: lowDetailAsteroidGeometries uses 5 sphere segments.
// - Line 1949: highDetailAsteroidGeometries uses 14 sphere segments.
//
// Sun and lighting:
// - Lines 1944-1945: placeholder-star attenuation distances control light falloff.
// - Lines 1969-1971: Sun intensity and attenuation distances control Solar System lighting.
//
// Orbits and planet data:
// - Line 1468: satelliteMoons starts the editable real-scale moon data table.
// - Lines 2136-2137: minimumRenderedMoonRadius and moonGeometry.segmentCount control moon rendering.
// - Lines 2345-2352: planet entries control fallback real-scale sizes, distances, tilts, and periods.
// - Line 2374: au(_:) converts moon kilometer measurements into simulation AU.
// - Line 2381: days(_:) converts moon periods from days into seconds.
//
// Materials, skybox, and stars:
// - Line 1722: skyTexture(size:stars:) controls sky texture resolution and star count.
// - Line 2262: sharedMoonSurfaceMaterial controls the cached moon texture and resolution.
// - Line 2473: the Moon texture case controls generated cratered lunar details.
// - Line 2644: skyTexture forwards the star count and hue shift to the renderer.
