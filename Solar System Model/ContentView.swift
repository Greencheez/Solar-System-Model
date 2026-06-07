import SwiftUI
import SceneKit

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
// Each case represents a separate navigable scene. The Solar System keeps its
// complete model, while the other cases intentionally contain only a central
// placeholder star so accurate system data can be added later without having
// to change the scene-switching UI or transport logic.
enum StarSystem: String, CaseIterable, Identifiable {
    case solarSystem = "Solar System"
    case alphaCentauri = "Alpha Centauri"
    case barnardsStar = "Barnard's Star"
    case sirius = "Sirius"
    case epsilonEridani = "Epsilon Eridani"

    var id: String { rawValue }
}

// MARK: - Scene Node Registry
// SceneKit's recursive name lookup walks the scene graph. This registry pays
// that traversal cost once when a scene is created, then stores direct node
// references for all frame-by-frame movement, animation, label, and lock work.
final class SceneNodeRegistry {
    private var nodesByName: [String: SCNNode] = [:]

    init(scene: SCNScene? = nil) {
        if let scene {
            rebuild(from: scene)
        }
    }

    func rebuild(from scene: SCNScene) {
        nodesByName.removeAll(keepingCapacity: true)
        register(subtree: scene.rootNode)
    }

    func register(subtree rootNode: SCNNode) {
        if let name = rootNode.name {
            nodesByName[name] = rootNode
        }
        rootNode.enumerateChildNodes { [weak self] node, _ in
            guard let name = node.name else { return }
            self?.nodesByName[name] = node
        }
    }

    func node(named name: String) -> SCNNode? {
        nodesByName[name]
    }
}

struct ContentView: View {
    // This value is intentionally simple: every click on Reset changes it,
    // which tells the SceneKit bridge to rebuild the scene from its initial
    // camera position, initial skybox position, and fresh planet animations.
    @State private var resetID = 0
    @State private var timeAcceleration: CGFloat = 1
    @State private var isLockMenuOpen = true
    @State private var lockedObjectName: String?
    @State private var cameraSpeedAUPerSecond: CGFloat = 0
    @State private var simulationElapsedSeconds: TimeInterval = 0
    @State private var selectedStarSystem: StarSystem = .solarSystem

    private static let simulationStartDate = DateComponents(
        calendar: Calendar(identifier: .gregorian),
        timeZone: TimeZone(secondsFromGMT: 0),
        year: 2026,
        month: 6,
        day: 1,
        hour: 0,
        minute: 0,
        second: 0
    ).date!
    private static let simulationDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss 'UTC'"
        return formatter
    }()

    var body: some View {
        ZStack {
            // The SceneKit view owns the entire interactive 3D experience.
            // SwiftUI is only used here as the app shell and lightweight title overlay.
            StarfieldSceneView(
                resetID: resetID,
                starSystem: selectedStarSystem,
                timeAcceleration: timeAcceleration,
                lockedObjectName: lockedObjectName,
                simulationElapsedSeconds: $simulationElapsedSeconds,
                cameraSpeedAUPerSecond: $cameraSpeedAUPerSecond
            )
                .ignoresSafeArea()

            VStack {
                HStack(alignment: .top) {
                    // The title overlay confirms what the user is viewing without
                    // interfering with the full-screen SceneKit navigation surface.
                    Text(selectedStarSystem.rawValue)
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
                    .onChange(of: selectedStarSystem) {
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
                            timeAcceleration = min(1_000_000_000, timeAcceleration * 10)
                        } label: {
                            Label("Faster", systemImage: "plus")
                        }

                        Button {
                            resetID += 1
                            timeAcceleration = 1
                            lockedObjectName = nil
                            cameraSpeedAUPerSecond = 0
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
                    Text(formattedSimulationTime)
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
                            ForEach(StarfieldSceneFactory.objectNames(for: selectedStarSystem), id: \.self) { name in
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
        }
    }

    private var formattedSimulationTime: String {
        let simulatedDate = Self.simulationStartDate.addingTimeInterval(simulationElapsedSeconds)
        return Self.simulationDateFormatter.string(from: simulatedDate)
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
    let timeAcceleration: CGFloat
    let lockedObjectName: String?
    @Binding var simulationElapsedSeconds: TimeInterval
    @Binding var cameraSpeedAUPerSecond: CGFloat

    func makeUIView(context: Context) -> SCNView {
        // Create the SceneKit view, attach the generated scene, and enable
        // SceneKit's built-in camera controls for UIKit platforms.
        let scnView = InteractiveSCNView_iOS()
        let scene = StarfieldSceneFactory.makeScene(for: starSystem)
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
        StarfieldSceneFactory.moveSkySphere(in: scene, to: cameraNode.position)

        return scnView
    }

    func updateUIView(_ uiView: SCNView, context: Context) {
        guard let interactiveView = uiView as? InteractiveSCNView_iOS else { return }
        interactiveView.resetSimulationIfNeeded(resetID: resetID, starSystem: starSystem)
        interactiveView.applyTimeAcceleration(timeAcceleration)
        StarfieldSceneFactory.applySimulationTime(simulationElapsedSeconds, to: uiView.scene)
    }
}

final class InteractiveSCNView_iOS: SCNView {
    // This camera reference is moved by the iOS key-command handlers below.
    weak var navigationCamera: SCNNode?
    private var currentResetID: Int?
    private var currentStarSystem: StarSystem?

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

    func resetSimulationIfNeeded(resetID: Int, starSystem: StarSystem) {
        // SwiftUI may call updateUIView often. This guard makes reset happen
        // only when the button has actually requested a new simulation state.
        guard currentResetID != resetID || currentStarSystem != starSystem else { return }
        currentResetID = resetID
        currentStarSystem = starSystem

        let scene = StarfieldSceneFactory.makeScene(for: starSystem)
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
    }

    func applyTimeAcceleration(_ factor: CGFloat) {
        StarfieldSceneFactory.applyTimeAcceleration(factor, to: scene)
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
    let timeAcceleration: CGFloat
    let lockedObjectName: String?
    @Binding var simulationElapsedSeconds: TimeInterval
    @Binding var cameraSpeedAUPerSecond: CGFloat

    func makeNSView(context: Context) -> InteractiveSCNView_macOS {
        // SCNView is the native macOS view that renders and drives SceneKit.
        // We disable SceneKit's built-in orbit controls because this app uses
        // a first-person/free-flight camera controlled by mouse drag and WASD.
        let scnView = InteractiveSCNView_macOS()
        scnView.speedUpdateHandler = { speed in
            DispatchQueue.main.async {
                cameraSpeedAUPerSecond = speed
            }
        }
        scnView.simulationTimeUpdateHandler = { elapsedSeconds in
            simulationElapsedSeconds = elapsedSeconds
        }
        scnView.resetSimulationIfNeeded(
            resetID: resetID,
            starSystem: starSystem,
            elapsedSeconds: simulationElapsedSeconds
        )
        scnView.applyTimeAcceleration(timeAcceleration)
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
            elapsedSeconds: simulationElapsedSeconds
        )
        nsView.applyTimeAcceleration(timeAcceleration)
        nsView.setLockedObjectName(lockedObjectName)
        nsView.speedUpdateHandler = { speed in
            DispatchQueue.main.async {
                cameraSpeedAUPerSecond = speed
            }
        }
        nsView.simulationTimeUpdateHandler = { elapsedSeconds in
            simulationElapsedSeconds = elapsedSeconds
        }
    }
}

final class InteractiveSCNView_macOS: SCNView {
    // MARK: Camera State
    // These properties track the active camera, mouse-look rotation, currently
    // pressed movement keys, and a timer that updates movement every frame.
    weak var navigationCamera: SCNNode?
    var speedUpdateHandler: ((CGFloat) -> Void)?
    var simulationTimeUpdateHandler: ((TimeInterval) -> Void)?
    private let nodeRegistry = SceneNodeRegistry()
    private var lastDragLocation: CGPoint?
    private var yaw: CGFloat = 0
    private var pitch: CGFloat = 0
    private var pressedKeys = Set<UInt16>()
    private var keyboardMonitor: Any?
    private var movementTimer: Timer?
    private var lastFrameTime = Date()
    private var currentResetID: Int?
    private var currentStarSystem: StarSystem?
    private var forwardLockTargetName: String?
    private var lockedCameraOffset: SCNVector3?
    private var currentTimeAcceleration: CGFloat = 1
    private var lastCameraSpeedPosition: SCNVector3?
    private var loadedMoonParentNames: Set<String> = ["Earth"]
    private var moonParentsBeingPreloaded = Set<String>()
    private var pendingMoonLoads: [(parentName: String, moonName: String)] = []
    private var currentSimulationElapsedSeconds: TimeInterval = 0
    private var latestCameraSpeed: CGFloat = 0
    private var lastHUDUpdateTime = Date.distantPast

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
        static let hudUpdatesPerSecond: TimeInterval = 10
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
    func resetSimulationIfNeeded(resetID: Int, starSystem: StarSystem, elapsedSeconds: TimeInterval) {
        guard currentResetID != resetID || currentStarSystem != starSystem else { return }
        currentResetID = resetID
        currentStarSystem = starSystem

        pressedKeys.removeAll()
        forwardLockTargetName = nil
        lockedCameraOffset = nil
        lastCameraSpeedPosition = nil
        loadedMoonParentNames = ["Earth"]
        moonParentsBeingPreloaded.removeAll()
        pendingMoonLoads.removeAll()
        lastDragLocation = nil
        yaw = 0
        pitch = 0
        lastFrameTime = Date()
        lastHUDUpdateTime = .distantPast
        currentSimulationElapsedSeconds = elapsedSeconds

        let scene = StarfieldSceneFactory.makeScene(for: starSystem)
        self.scene = scene
        backgroundColor = .black
        allowsCameraControl = false
        isPlaying = true
        antialiasingMode = .multisampling2X

        let cameraNode = StarfieldSceneFactory.makeCameraNode()
        scene.rootNode.addChildNode(cameraNode)
        nodeRegistry.rebuild(from: scene)
        pointOfView = cameraNode
        navigationCamera = cameraNode
        StarfieldSceneFactory.moveSkySphere(using: nodeRegistry, to: cameraNode.position)
        StarfieldSceneFactory.applySimulationTime(currentSimulationElapsedSeconds, using: nodeRegistry)
        applyTimeAcceleration(currentTimeAcceleration)
    }

    func applyTimeAcceleration(_ factor: CGFloat) {
        currentTimeAcceleration = min(max(factor, 1), 1_000_000_000)
        StarfieldSceneFactory.applyTimeAcceleration(currentTimeAcceleration, to: scene)
    }

    func setLockedObjectName(_ objectName: String?) {
        guard forwardLockTargetName != objectName else { return }

        if let previousName = forwardLockTargetName,
           let markerNode = nodeRegistry.node(named: "\(previousName) Distance Marker") {
            updateMarkerColor(markerNode, locked: false)
        }

        guard let objectName else {
            forwardLockTargetName = nil
            lockedCameraOffset = nil
            return
        }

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
        currentSimulationElapsedSeconds += deltaTime * Double(currentTimeAcceleration)
        StarfieldSceneFactory.applySimulationTime(currentSimulationElapsedSeconds, using: nodeRegistry)
        let previousCameraPosition = lastCameraSpeedPosition

        if let cam = navigationCamera {
            updateLockedCameraPosition()
            updateLoadedSatelliteSystems(cameraPosition: cam.presentation.position)
            processNextPendingMoonLoad()
            updateDistanceMarkers(cameraPosition: cam.presentation.position)
            updateSatelliteOrbitVisibility(cameraPosition: cam.presentation.position)
            updateLockedCameraAim()
        }

        guard !pressedKeys.isEmpty else {
            publishActualCameraSpeed(from: previousCameraPosition, over: deltaTime)
            publishHUDIfNeeded(at: now)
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
        let cameraPosition = cam.presentation.position
        let shifted = NSEvent.modifierFlags.contains(.shift)

        let worldDirection = worldDirection(for: direction)
        let speed = cameraSpeed(
            near: cameraPosition,
            shifted: shifted
        )
        move(inWorldDirection: worldDirection, distance: speed * deltaTime)
        refreshLockedCameraOffset()
        updateLockedCameraAim()
        publishActualCameraSpeed(from: previousCameraPosition, over: deltaTime)
        publishHUDIfNeeded(at: now)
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
        latestCameraSpeed = speed
    }

    private func publishHUDIfNeeded(at now: Date) {
        let updateInterval = 1 / DistanceMarkerTuning.hudUpdatesPerSecond
        guard now.timeIntervalSince(lastHUDUpdateTime) >= updateInterval else { return }
        lastHUDUpdateTime = now
        speedUpdateHandler?(latestCameraSpeed)
        simulationTimeUpdateHandler?(currentSimulationElapsedSeconds)
    }

    private func publishActualCameraSpeed(from previousCameraPosition: SCNVector3?, over deltaTime: TimeInterval) {
        guard let cam = navigationCamera else { return }
        let currentCameraPosition = cam.presentation.position
        defer { lastCameraSpeedPosition = currentCameraPosition }

        guard let previousCameraPosition, deltaTime > 0 else {
            publishCameraSpeed(0)
            return
        }

        publishCameraSpeed(distanceBetween(previousCameraPosition, currentCameraPosition) / CGFloat(deltaTime))
    }

    private func distanceToNearestSolarSystemSurface(from cameraPosition: SCNVector3) -> CGFloat {
        // Speed is based only on the nearest object's current rendered surface
        // distance. It does not depend on movement direction or lock state.
        var nearestDistance = CGFloat.greatestFiniteMagnitude
        for object in StarfieldSceneFactory.navigationObjects(using: nodeRegistry) {
            guard let node = nodeRegistry.node(named: object.nodeName) else { continue }
            let objectPosition = node.presentation.worldPosition
            let centerDistance = distanceBetween(cameraPosition, objectPosition)
            let surfaceDistance = centerDistance - object.radius
            nearestDistance = min(nearestDistance, surfaceDistance)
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
        for object in StarfieldSceneFactory.navigationObjects(using: nodeRegistry) {
            guard
                let bodyNode = nodeRegistry.node(named: object.nodeName),
                let markerNode = nodeRegistry.node(named: object.markerNodeName)
            else { continue }

            let bodyPosition = bodyNode.presentation.worldPosition
            let distance = max(distanceBetween(cameraPosition, bodyPosition), 0.001)
            let surfaceDistance = max(distance - object.radius, 0)
            if let visibilityDistance = object.markerVisibilitySurfaceDistance {
                markerNode.opacity = surfaceDistance <= visibilityDistance ? 1 : 0
            } else {
                markerNode.opacity = 1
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
            guard let parentNode = nodeRegistry.node(named: parentName) else { continue }
            let distanceToParent = distanceBetween(cameraPosition, parentNode.presentation.worldPosition)

            if distanceToParent <= StarfieldSceneFactory.satellitePreloadDistance {
                enqueueMoonSystemIfNeeded(parentName)
            } else if distanceToParent > StarfieldSceneFactory.satelliteUnloadDistance,
                      loadedMoonParentNames.contains(parentName) || moonParentsBeingPreloaded.contains(parentName) {
                pendingMoonLoads.removeAll { $0.parentName == parentName }
                StarfieldSceneFactory.removeMoons(for: parentName, from: parentNode)
                nodeRegistry.rebuild(from: scene)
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
            scene != nil
        else { return }

        let pending = pendingMoonLoads.removeFirst()
        guard
            moonParentsBeingPreloaded.contains(pending.parentName),
            let parentNode = nodeRegistry.node(named: pending.parentName)
        else { return }

        if let moonRoot = StarfieldSceneFactory.addMoon(named: pending.moonName, to: parentNode) {
            nodeRegistry.register(subtree: moonRoot)
        }
        StarfieldSceneFactory.applySimulationTime(currentSimulationElapsedSeconds, using: nodeRegistry)

        if !pendingMoonLoads.contains(where: { $0.parentName == pending.parentName }) {
            moonParentsBeingPreloaded.remove(pending.parentName)
            loadedMoonParentNames.insert(pending.parentName)
        }
    }

    private func updateSatelliteOrbitVisibility(cameraPosition: SCNVector3) {
        // Moon orbit guides are useful only when the user is near the planet
        // they belong to. Keeping them hidden at solar-system scale prevents
        // the outer planet systems from turning into dense unreadable rings.
        // Lazy systems are already preloaded by this point, so their whole
        // orbit-plane subtree can fade in smoothly without allocating assets.
        for moon in StarfieldSceneFactory.satelliteMoons {
            guard
                let parentNode = nodeRegistry.node(named: moon.parentName),
                let ringNode = nodeRegistry.node(named: moon.orbitRingName)
            else { continue }

            let distanceToParent = distanceBetween(cameraPosition, parentNode.presentation.worldPosition)
            if moon.parentName == "Earth" {
                ringNode.opacity = distanceToParent <= StarfieldSceneFactory.satelliteOrbitVisibilityDistance ? 1 : 0
                continue
            }

            let fadeProgress = min(
                max(
                    (StarfieldSceneFactory.satelliteOrbitVisibilityDistance - distanceToParent) /
                        StarfieldSceneFactory.satelliteAppearanceFadeDistance,
                    0
                ),
                1
            )
            let orbitPlaneNode = nodeRegistry.node(named: "\(moon.name) Tilted Orbit Plane")
            orbitPlaneNode?.opacity = fadeProgress
            ringNode.opacity = 1
        }
    }

    private func lockCamera(to targetName: String) {
        // Locking now comes only from the SwiftUI side menu. When a body is
        // selected, the camera moves close enough to see it, stores that local
        // offset, and then follows the body's animated presentation position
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
        if let markerNode = nodeRegistry.node(named: "\(targetName) Distance Marker") {
            updateMarkerColor(markerNode, locked: true)
        }
        orientCamera(toward: target.position)
        StarfieldSceneFactory.moveSkySphere(using: nodeRegistry, to: cam.position)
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
        StarfieldSceneFactory.moveSkySphere(using: nodeRegistry, to: cam.position)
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
            let object = StarfieldSceneFactory.navigationObjects(using: nodeRegistry).first(where: { $0.nodeName == targetName }),
            let node = nodeRegistry.node(named: object.nodeName)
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
        markerNode.geometry?.materials.forEach { material in
            material.multiply.contents = color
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
        cam.position = SCNVector3(
            cam.position.x + direction.x * distance,
            cam.position.y + direction.y * distance,
            cam.position.z + direction.z * distance
        )

        // The sky sphere moves at the same rate as the camera, so the viewer
        // can fly forever without reaching or clipping through the skybox edge.
        StarfieldSceneFactory.moveSkySphere(using: nodeRegistry, to: cam.position)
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
    static let satelliteOrbitVisibilityDistance: CGFloat = 0.5
    static let satelliteAppearanceFadeDistance: CGFloat = 0.08
    static let satellitePreloadDistance: CGFloat = 1.5
    static let satelliteUnloadDistance: CGFloat = 1.75
    static let moonOrbitSegmentCount = 128
    static let minimumRenderedMoonRadius: CGFloat = 0.000003
    private static let skySphereNodeName = "Spherical Star Skybox"
    private static let astronomicalUnitScale: CGFloat = 1
    private static let sunRadius: CGFloat = 0.00465047
    private static let sunRotationDuration: TimeInterval = 45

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
    }

    static var coreNavigationObjects: [NavigationObject] {
        // The Sun plus every planet participates in adaptive camera speed.
        // Planet positions are animated, so InteractiveSCNView_macOS resolves
        // these names against live presentation nodes every movement frame.
        [NavigationObject(nodeName: "Sun", radius: sunRadius, markerVisibilitySurfaceDistance: nil, isMoon: false)] +
            Planet.modelPlanets.map { NavigationObject(nodeName: $0.name, radius: $0.visualRadius, markerVisibilitySurfaceDistance: nil, isMoon: false) } +
            earthMoons.map {
                NavigationObject(
                    nodeName: $0.name,
                    radius: $0.radius,
                    markerVisibilitySurfaceDistance: nil,
                    isMoon: true
                )
            }
    }

    static func navigationObjects(using registry: SceneNodeRegistry) -> [NavigationObject] {
        // Runtime navigation includes the always-present Sun, planets, and
        // Earth's Moon, plus any lazily loaded moon nodes that currently exist
        // near the camera. Unloaded moons are not searched or considered for
        // speed, which avoids paying for objects that are not in the scene.
        if registry.node(named: "Sun") != nil {
            return coreNavigationObjects + lazyMoons.compactMap { moon in
                guard registry.node(named: moon.name) != nil else { return nil }
                return NavigationObject(
                    nodeName: moon.name,
                    radius: moon.radius,
                    markerVisibilitySurfaceDistance: nil,
                    isMoon: true
                )
            }
        }

        guard let placeholderSystem = StarSystem.allCases.first(where: {
            $0 != .solarSystem &&
                registry.node(named: $0.rawValue) != nil
        }) else { return [] }

        return [
            NavigationObject(
                nodeName: placeholderSystem.rawValue,
                radius: sunRadius,
                markerVisibilitySurfaceDistance: nil,
                isMoon: false
            )
        ]
    }

    static func objectNames(for starSystem: StarSystem) -> [String] {
        // SwiftUI uses this list to build the lock-on side menu. It stays
        // intentionally small so the UI remains usable after adding many
        // lazily loaded moons to the 3D scene.
        starSystem == .solarSystem
            ? coreNavigationObjects.map(\.nodeName)
            : [starSystem.rawValue]
    }

    static var lazyMoonParentNames: [String] {
        Array(Set(lazyMoons.map(\.parentName))).sorted()
    }

    static func moonNames(for parentName: String) -> [String] {
        satelliteMoons
            .filter { $0.parentName == parentName }
            .map(\.name)
    }

    private static var earthMoons: [PlanetMoon] {
        satelliteMoons.filter { $0.parentName == "Earth" }
    }

    private static var lazyMoons: [PlanetMoon] {
        satelliteMoons.filter { $0.parentName != "Earth" }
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

        // Uranus
        PlanetMoon(parentName: "Uranus", name: "Miranda", radius: au(235.8), orbitRadius: au(129_900), orbitDuration: days(1.41348), rotationDuration: days(1.41348), orbitTilt: SCNVector3(degrees(4.34), degrees(5), degrees(-2)), axialTilt: 0),
        PlanetMoon(parentName: "Uranus", name: "Ariel", radius: au(578.9), orbitRadius: au(190_900), orbitDuration: days(2.52038), rotationDuration: days(2.52038), orbitTilt: SCNVector3(degrees(0.04), degrees(-4), degrees(3)), axialTilt: 0),
        PlanetMoon(parentName: "Uranus", name: "Umbriel", radius: au(584.7), orbitRadius: au(266_000), orbitDuration: days(4.14418), rotationDuration: days(4.14418), orbitTilt: SCNVector3(degrees(0.13), degrees(3), degrees(-5)), axialTilt: 0),
        PlanetMoon(parentName: "Uranus", name: "Titania", radius: au(788.9), orbitRadius: au(436_300), orbitDuration: days(8.70587), rotationDuration: days(8.70587), orbitTilt: SCNVector3(degrees(0.08), degrees(-6), degrees(2)), axialTilt: 0),
        PlanetMoon(parentName: "Uranus", name: "Oberon", radius: au(761.4), orbitRadius: au(583_500), orbitDuration: days(13.46323), rotationDuration: days(13.46323), orbitTilt: SCNVector3(degrees(0.07), degrees(6), degrees(-4)), axialTilt: 0),

        // Neptune
        PlanetMoon(parentName: "Neptune", name: "Naiad", radius: au(33.0), orbitRadius: au(48_227), orbitDuration: days(0.29440), rotationDuration: days(0.29440), orbitTilt: SCNVector3(degrees(4.75), degrees(3), degrees(-2)), axialTilt: 0),
        PlanetMoon(parentName: "Neptune", name: "Thalassa", radius: au(41.0), orbitRadius: au(50_074), orbitDuration: days(0.31148), rotationDuration: days(0.31148), orbitTilt: SCNVector3(degrees(0.21), degrees(-3), degrees(2)), axialTilt: 0),
        PlanetMoon(parentName: "Neptune", name: "Despina", radius: au(75.0), orbitRadius: au(52_526), orbitDuration: days(0.33466), rotationDuration: days(0.33466), orbitTilt: SCNVector3(degrees(0.07), degrees(4), degrees(-3)), axialTilt: 0),
        PlanetMoon(parentName: "Neptune", name: "Galatea", radius: au(88.0), orbitRadius: au(61_953), orbitDuration: days(0.42875), rotationDuration: days(0.42875), orbitTilt: SCNVector3(degrees(0.05), degrees(-5), degrees(4)), axialTilt: 0),
        PlanetMoon(parentName: "Neptune", name: "Larissa", radius: au(97.0), orbitRadius: au(73_548), orbitDuration: days(0.55465), rotationDuration: days(0.55465), orbitTilt: SCNVector3(degrees(0.20), degrees(5), degrees(-4)), axialTilt: 0),
        PlanetMoon(parentName: "Neptune", name: "Hippocamp", radius: au(17.4), orbitRadius: au(105_283), orbitDuration: days(0.93620), rotationDuration: days(0.93620), orbitTilt: SCNVector3(degrees(0.06), degrees(-4), degrees(1)), axialTilt: 0),
        PlanetMoon(parentName: "Neptune", name: "Proteus", radius: au(210.0), orbitRadius: au(117_647), orbitDuration: days(1.12231), rotationDuration: days(1.12231), orbitTilt: SCNVector3(degrees(0.08), degrees(6), degrees(-3)), axialTilt: 0),
        PlanetMoon(parentName: "Neptune", name: "Triton", radius: au(1_353.4), orbitRadius: au(354_759), orbitDuration: days(5.87685), rotationDuration: days(5.87685), orbitTilt: SCNVector3(degrees(156.9), degrees(-7), degrees(5)), axialTilt: degrees(157)),
        PlanetMoon(parentName: "Neptune", name: "Nereid", radius: au(170.0), orbitRadius: au(5_513_400), orbitDuration: days(360.13), rotationDuration: days(0.48), orbitTilt: SCNVector3(degrees(7.23), degrees(8), degrees(-6)), axialTilt: 0)
    ]

    static func makeCameraNode() -> SCNNode {
        // The reset flow and initial scene setup both use this same camera
        // builder so the starting viewpoint is always identical.
        let cameraNode = SCNNode()
        cameraNode.camera = SCNCamera()
        cameraNode.camera?.fieldOfView = 70
        cameraNode.camera?.zNear = 0.000001
        cameraNode.camera?.zFar = starfieldSideLength * 2
        cameraNode.position = cameraSpawnPosition
        return cameraNode
    }

    static func applyTimeAcceleration(_ factor: CGFloat, to scene: SCNScene?) {
        // Time acceleration is applied before SwiftUI passes elapsed simulation
        // time into applySimulationTime(_:to:). This function remains as the
        // platform bridge hook, but manual orbit placement avoids tiny
        // SCNAction deltas being visually skipped at low time speeds.
        _ = min(max(factor, 1), 1_000_000_000)
    }

    static func applySimulationTime(_ elapsedSeconds: TimeInterval, using registry: SceneNodeRegistry) {
        if let sun = registry.node(named: "Sun") {
            sun.eulerAngles.y = angle(for: elapsedSeconds, duration: sunRotationDuration)
        }

        for planet in Planet.modelPlanets {
            registry
                .node(named: "\(planet.name) Orbit Spinner")?
                .eulerAngles.y = angle(for: elapsedSeconds, duration: planet.orbitDuration)

            if let planetNode = registry.node(named: planet.name) {
                planetNode.eulerAngles = SCNVector3(0, angle(for: elapsedSeconds, duration: planet.rotationDuration), planet.axialTilt)
            }
        }

        for moon in satelliteMoons {
            registry
                .node(named: moon.orbitSpinnerName)?
                .eulerAngles.y = angle(for: elapsedSeconds, duration: moon.orbitDuration)

            if let moonNode = registry.node(named: moon.name) {
                moonNode.eulerAngles = SCNVector3(0, angle(for: elapsedSeconds, duration: moon.rotationDuration), moon.axialTilt)
            }
        }
    }

    static func applySimulationTime(_ elapsedSeconds: TimeInterval, to scene: SCNScene?) {
        guard let scene else { return }
        applySimulationTime(elapsedSeconds, using: SceneNodeRegistry(scene: scene))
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

    static func moveSkySphere(using registry: SceneNodeRegistry, to position: SCNVector3) {
        registry.node(named: skySphereNodeName)?.position = position
    }

    static func makeScene(for starSystem: StarSystem) -> SCNScene {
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
            addSolarSystem(to: scene)
        } else {
            addPlaceholderStarSystem(starSystem, to: scene)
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
        material.diffuse.contents = skyTexture(size: 2048, stars: 8500)
        material.emission.contents = material.diffuse.contents
        material.lightingModel = .constant
        material.isDoubleSided = true
        material.writesToDepthBuffer = false
        sphere.firstMaterial = material

        let node = SCNNode(geometry: sphere)
        node.name = skySphereNodeName
        node.renderingOrder = -1000
        scene.rootNode.addChildNode(node)
    }

    private static func addSolarSystem(to scene: SCNScene) {
        // All model content lives under one parent node at the origin. This
        // makes it clear that the solar system is the center of the skybox and
        // avoids leaving random free-floating stars inside the navigable area.
        let solarSystem = SCNNode()
        solarSystem.name = "Centered Solar System Model"

        addSun(to: solarSystem)
        Planet.modelPlanets.forEach { planet in
            addPlanet(planet, to: solarSystem)
        }

        scene.rootNode.addChildNode(solarSystem)
    }

    private static func addPlaceholderStarSystem(_ starSystem: StarSystem, to scene: SCNScene) {
        // These systems are separate destinations, but their detailed physical
        // data is intentionally left open for later. A central star provides a
        // visible arrival point, a lock target, and a parent node under which
        // accurate stars, planets, and orbital data can be added independently.
        let systemRoot = SCNNode()
        systemRoot.name = "\(starSystem.rawValue) Placeholder System"

        let starGeometry = SCNSphere(radius: sunRadius)
        starGeometry.segmentCount = 96
        starGeometry.firstMaterial = sunSurfaceMaterial()

        let starNode = SCNNode(geometry: starGeometry)
        starNode.name = starSystem.rawValue
        systemRoot.addChildNode(starNode)
        addDistanceMarker(named: starSystem.rawValue, radius: sunRadius, to: starNode)

        let starLight = SCNLight()
        starLight.type = .omni
        starLight.intensity = 6_500
        starLight.attenuationStartDistance = 0.02
        starLight.attenuationEndDistance = 32

        let lightNode = SCNNode()
        lightNode.light = starLight
        starNode.addChildNode(lightNode)

        scene.rootNode.addChildNode(systemRoot)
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
        // PLANET ORBIT STRUCTURE:
        // 1. orbitPlaneNode is tilted in 3D, so the planet's whole orbit is not
        //    locked to the flat X/Z plane.
        // 2. orbitSpinnerNode rotates forever inside that tilted plane.
        // 3. planetNode is offset from the Sun by orbitRadius, so spinning the
        //    parent makes the planet orbit around the Sun.
        let orbitPlaneNode = SCNNode()
        orbitPlaneNode.name = "\(planet.name) Tilted Orbit Plane"
        orbitPlaneNode.eulerAngles = planet.orbitTilt
        solarSystem.addChildNode(orbitPlaneNode)

        // The orbit ring is visual-only. It is added to the same tilted parent
        // as the planet, so the guide ring matches the 3D path the planet takes.
        addOrbitRing(radius: planet.orbitRadius, color: planet.orbitColor, to: orbitPlaneNode)

        let orbitSpinnerNode = SCNNode()
        orbitSpinnerNode.name = "\(planet.name) Orbit Spinner"
        orbitPlaneNode.addChildNode(orbitSpinnerNode)

        let planetGeometry = SCNSphere(radius: planet.visualRadius)
        planetGeometry.segmentCount = 64
        planetGeometry.firstMaterial = planetSurfaceMaterial(for: planet)

        let planetNode = SCNNode(geometry: planetGeometry)
        planetNode.name = planet.name
        planetNode.position = SCNVector3(planet.orbitRadius, 0, 0)
        planetNode.eulerAngles.z = planet.axialTilt
        orbitSpinnerNode.addChildNode(planetNode)
        addDistanceMarker(named: planet.name, radius: planet.visualRadius, to: planetNode)

        if let ring = planet.ring {
            addPlanetaryRing(ring, to: planetNode)
        }

        if planet.name == "Earth" {
            addMoons(for: planet.name, to: planetNode)
        }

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
            _ = addMoon(named: moon.name, to: planetNode)
        }
    }

    @discardableResult
    static func addMoon(named moonName: String, to planetNode: SCNNode) -> SCNNode? {
        // The staged loader calls this for one moon per frame. Keeping the
        // lookup and duplicate guard in the scene factory also makes this API
        // safe for future systems that may request individual satellites.
        guard
            let moon = satelliteMoons.first(where: { $0.name == moonName }),
            planetNode.childNode(withName: "\(moon.name) Tilted Orbit Plane", recursively: false) == nil
        else { return nil }

        return addSatelliteMoon(moon, to: planetNode)
    }

    static func removeMoons(for parentName: String, from planetNode: SCNNode) {
        // Lazy systems are removed as whole tilted-orbit subtrees. The moon
        // geometry, marker text, orbit ring, and spinner all live inside that
        // parent, so removal is cheap and complete.
        for moon in satelliteMoons where moon.parentName == parentName {
            planetNode
                .childNode(withName: "\(moon.name) Tilted Orbit Plane", recursively: false)?
                .removeFromParentNode()
        }
    }

    private static func addSatelliteMoon(_ moon: PlanetMoon, to planetNode: SCNNode) -> SCNNode {
        let moonOrbitPlaneNode = SCNNode()
        moonOrbitPlaneNode.name = "\(moon.name) Tilted Orbit Plane"
        moonOrbitPlaneNode.eulerAngles = moon.orbitTilt
        moonOrbitPlaneNode.opacity = moon.parentName == "Earth" ? 1 : 0
        planetNode.addChildNode(moonOrbitPlaneNode)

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
        moonNode.position = SCNVector3(moon.orbitRadius, 0, 0)
        moonNode.eulerAngles.z = moon.axialTilt
        moonOrbitSpinnerNode.addChildNode(moonNode)
        addDistanceMarker(named: moon.name, radius: moon.radius, to: moonNode)

        // Moon orbit and rotation are applied from absolute simulation time in
        // applySimulationTime(_:to:), matching the planet animation system.
        return moonOrbitPlaneNode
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
        // Markers stay attached to their body and face the camera. The
        // InteractiveSCNView scales them based on camera distance, so the white
        // name remains the same apparent screen size at any range. A textured
        // plane is much cheaper to render than tessellated, extruded SCNText.
        let markerImage = markerImage(named: name)
        let imageSize = markerImageSize(markerImage)
        let aspectRatio = max(imageSize.width / max(imageSize.height, 1), 1)
        let textScale = radius * 0.24
        let markerPlane = SCNPlane(width: aspectRatio * textScale, height: textScale)
        markerPlane.firstMaterial = markerMaterial(texture: markerImage)

        let markerRoot = SCNNode(geometry: markerPlane)
        markerRoot.name = "\(name) Distance Marker"
        markerRoot.position = SCNVector3(0, radius + 0.00001, 0)
        markerRoot.opacity = 1
        markerRoot.renderingOrder = 1000

        let billboard = SCNBillboardConstraint()
        billboard.freeAxes = .all
        markerRoot.constraints = [billboard]

        // The un-compensated text is only a fraction of its object's real
        // radius. updateDistanceMarkers later applies inverse-radius and
        // distance compensation so this remains a stable screen-space label.
        bodyNode.addChildNode(markerRoot)
    }

    private static func markerMaterial(texture: Any) -> SCNMaterial {
        // The bitmap contains white text with transparent surroundings.
        // multiply.contents changes white to the lock color without rebuilding
        // geometry or touching materials during every frame.
        let material = SCNMaterial()
        material.diffuse.contents = texture
        material.multiply.contents = markerUnlockedColor
        material.lightingModel = .constant
        material.isDoubleSided = true
        material.writesToDepthBuffer = false
        material.readsFromDepthBuffer = false
        material.transparencyMode = .aOne
        return material
    }

    private static var markerImageCache: [String: Any] = [:]

    private static func markerImage(named name: String) -> Any {
        if let cachedImage = markerImageCache[name] {
            return cachedImage
        }

        #if canImport(UIKit)
        let font = UIFont.systemFont(ofSize: 48, weight: .semibold)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: UIColor.white
        ]
        let measuredSize = (name as NSString).size(withAttributes: attributes)
        let canvasSize = CGSize(width: ceil(measuredSize.width) + 16, height: ceil(measuredSize.height) + 12)
        let renderer = UIGraphicsImageRenderer(size: canvasSize)
        let image = renderer.image { _ in
            (name as NSString).draw(at: CGPoint(x: 8, y: 6), withAttributes: attributes)
        }
        #elseif canImport(AppKit)
        let font = NSFont.systemFont(ofSize: 48, weight: .semibold)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.white
        ]
        let measuredSize = (name as NSString).size(withAttributes: attributes)
        let canvasSize = NSSize(width: ceil(measuredSize.width) + 16, height: ceil(measuredSize.height) + 12)
        let image = NSImage(size: canvasSize)
        image.lockFocus()
        (name as NSString).draw(at: NSPoint(x: 8, y: 6), withAttributes: attributes)
        image.unlockFocus()
        #endif

        markerImageCache[name] = image
        return image
    }

    private static func markerImageSize(_ image: Any) -> CGSize {
        #if canImport(UIKit)
        return (image as? UIImage)?.size ?? CGSize(width: 1, height: 1)
        #elseif canImport(AppKit)
        return (image as? NSImage)?.size ?? CGSize(width: 1, height: 1)
        #endif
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
            Planet(name: "Mercury", orbitRadius: astronomicalUnitScale * 0.387, visualRadius: 0.00001631, emissionColor: nil, specularColor: sceneColor(white: 0.08), shininess: 0.12, orbitColor: orbitGuideColor, orbitTilt: SCNVector3(degrees(7), degrees(2), degrees(-3)), axialTilt: degrees(2), orbitDuration: 7_600_521.6, rotationDuration: 5_067_000, ring: nil),
            Planet(name: "Venus", orbitRadius: astronomicalUnitScale * 0.723, visualRadius: 0.00004045, emissionColor: nil, specularColor: sceneColor(white: 0.18), shininess: 0.25, orbitColor: orbitGuideColor, orbitTilt: SCNVector3(degrees(3), degrees(-4), degrees(6)), axialTilt: degrees(177), orbitDuration: 19_414_166.4, rotationDuration: 20_995_200, ring: nil),
            Planet(name: "Earth", orbitRadius: astronomicalUnitScale, visualRadius: 0.00004259, emissionColor: sceneColor(red: 0.01, green: 0.03, blue: 0.07), specularColor: sceneColor(white: 0.42), shininess: 0.75, orbitColor: orbitGuideColor, orbitTilt: SCNVector3(degrees(0), degrees(0), degrees(0)), axialTilt: degrees(23.5), orbitDuration: 31_558_118.4, rotationDuration: 86_164, ring: nil),
            Planet(name: "Mars", orbitRadius: astronomicalUnitScale * 1.524, visualRadius: 0.00002266, emissionColor: nil, specularColor: sceneColor(white: 0.12), shininess: 0.18, orbitColor: orbitGuideColor, orbitTilt: SCNVector3(degrees(5), degrees(7), degrees(-2)), axialTilt: degrees(25), orbitDuration: 59_355_072, rotationDuration: 88_642, ring: nil),
            Planet(name: "Jupiter", orbitRadius: astronomicalUnitScale * 5.203, visualRadius: 0.00046733, emissionColor: nil, specularColor: sceneColor(white: 0.18), shininess: 0.3, orbitColor: orbitGuideColor, orbitTilt: SCNVector3(degrees(-4), degrees(11), degrees(3)), axialTilt: degrees(3), orbitDuration: 374_335_776, rotationDuration: 35_730, ring: nil),
            Planet(name: "Saturn", orbitRadius: astronomicalUnitScale * 9.537, visualRadius: 0.00038926, emissionColor: nil, specularColor: sceneColor(white: 0.2), shininess: 0.32, orbitColor: orbitGuideColor, orbitTilt: SCNVector3(degrees(9), degrees(-13), degrees(5)), axialTilt: degrees(26.7), orbitDuration: 929_594_608, rotationDuration: 38_362, ring: PlanetaryRing(radius: 0.000936, thickness: 0.000012, tilt: degrees(18), color: sceneColor(red: 0.88, green: 0.78, blue: 0.55))),
            Planet(name: "Uranus", orbitRadius: astronomicalUnitScale * 19.191, visualRadius: 0.00016953, emissionColor: nil, specularColor: sceneColor(white: 0.24), shininess: 0.45, orbitColor: orbitGuideColor, orbitTilt: SCNVector3(degrees(-13), degrees(9), degrees(-8)), axialTilt: degrees(98), orbitDuration: 2_651_218_560, rotationDuration: 62_064, ring: PlanetaryRing(radius: 0.00034, thickness: 0.000006, tilt: degrees(82), color: sceneColor(red: 0.60, green: 0.90, blue: 0.94))),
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
        guard duration > 0 else { return 0 }
        let progress = elapsedSeconds.truncatingRemainder(dividingBy: duration) / duration
        return CGFloat(progress) * .pi * 2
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

    private static var bodyTextureCache: [String: Any] = [:]

    private static func bodyTexture(named name: String, size: Int) -> Any {
        // Generates equirectangular-style procedural body textures. The
        // textures are not photographic maps, but they encode recognizable
        // real features: Earth's oceans/clouds, Mars polar caps, Jupiter's
        // bands and storm, Saturn's muted stripes, and cratered rocky worlds.
        // Generated images are retained so Reset and system changes reuse them.
        let cacheKey = "\(name)-\(size)"
        if let cachedTexture = bodyTextureCache[cacheKey] {
            return cachedTexture
        }

        #if canImport(UIKit)
        let rect = CGRect(x: 0, y: 0, width: size, height: size)
        let renderer = UIGraphicsImageRenderer(size: rect.size)
        let generatedTexture = renderer.image { ctx in
            drawBodyTexture(named: name, size: size, in: ctx.cgContext)
        }
        #elseif canImport(AppKit)
        let img = NSImage(size: NSSize(width: size, height: size))
        img.lockFocus()
        if let ctx = NSGraphicsContext.current?.cgContext {
            drawBodyTexture(named: name, size: size, in: ctx)
        }
        img.unlockFocus()
        let generatedTexture = img
        #endif

        bodyTextureCache[cacheKey] = generatedTexture
        return generatedTexture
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

    private static var skyTextureCache: [String: Any] = [:]

    private static func skyTexture(size: Int, stars: Int) -> Any {
        // Generates the bitmap texture that is mapped onto the inside of the
        // sky sphere. Only the texture stars remain; there are no random 3D
        // star objects inside the solar-system model area. The expensive star
        // drawing is cached so scene resets reuse the same finished texture.
        let cacheKey = "\(size)-\(stars)"
        if let cachedTexture = skyTextureCache[cacheKey] {
            return cachedTexture
        }

        #if canImport(UIKit)
        let generatedTexture = renderStarsImage_iOS(size: size, starCount: stars, hueShift: 0.04)
        #elseif canImport(AppKit)
        let generatedTexture = renderStarsImage_macOS(size: size, starCount: stars, hueShift: 0.04)
        #endif

        skyTextureCache[cacheKey] = generatedTexture
        return generatedTexture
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
// Performance architecture:
// - Line 33: SceneNodeRegistry begins the direct-reference cache used instead of recursive scene searches.
// - Line 34: nodesByName stores each named SCNNode once.
// - Line 42: rebuild(from:) refreshes the registry after a scene reset or moon-system removal.
// - Line 47: register(subtree:) adds a lazily loaded moon without rescanning the whole scene.
// - Line 439: nodeRegistry is the macOS view's persistent scene-node cache.
// - Line 485: hudUpdatesPerSecond controls SwiftUI telemetry refresh frequency; simulation rendering stays at 60 Hz.
// - Line 537: multisampling2X controls macOS antialiasing quality and GPU cost.
// - Lines 667-672: updateMovement advances and renders simulation time directly in SceneKit.
// - Lines 746-751: publishHUDIfNeeded throttles speed and clock state updates.
//
// Star-system selection and HUD:
// - Lines 19-25: StarSystem lists all selectable destinations.
// - Line 72: selectedStarSystem controls the starting destination.
// - Line 74: simulationStartDate sets 2026-06-01 00:00:00 UTC.
// - Line 84: simulationDateFormatter is cached instead of recreated on every HUD refresh.
// - Line 114: the Picker builds the star-system dropdown.
// - Line 134: the Slower button divides time acceleration by 10.
// - Line 146: the Faster button multiplies time acceleration by 10 up to 1,000,000,000x.
// - Lines 172-173: the speed and accelerated UTC clock HUD text.
// - Lines 397 and 426: simulationTimeUpdateHandler sends throttled SceneKit time to SwiftUI.
//
// Camera movement and lock behavior:
// - Line 472: asymptoticApproachRatePerSecond controls WASD speed from nearest-surface distance.
// - Line 473: scrollNudgeSeconds controls scroll-wheel travel.
// - Line 474: markerClickStandoffMultiplier controls lock distance as a multiple of object radius.
// - Line 475: minimumMarkerClickStandoff is the minimum lock distance for tiny bodies.
// - Lines 771-772: adaptive speed reads current body positions through nodeRegistry.
// - Lines 1001-1002: lock targeting uses cached navigation objects and nodes.
//
// Labels and markers:
// - Line 483: planetMarkerScalePerDistance controls constant on-screen star and planet label size.
// - Line 484: moonMarkerScalePerDistance controls the smaller moon label size.
// - Line 793: updateDistanceMarkers performs cached position and scale updates.
// - Line 1686: addDistanceMarker creates a lightweight textured SCNPlane label.
// - Line 1694: textScale controls the label's base size relative to body radius.
// - Line 1700: markerRoot.position controls the label offset above its body.
// - Line 1729: markerImageCache retains one rendered bitmap per object name.
// - Line 1731: markerImage(named:) controls label font size, weight, and padding.
//
// Smooth moon-system loading:
// - Lines 453-455: loaded, preloading, and pending collections track lazy systems.
// - Line 825: updateLoadedSatelliteSystems handles preload and unload thresholds.
// - Line 837: satellitePreloadDistance starts queueing moons before they become visible.
// - Line 843: rebuilding the registry after removal clears stale node references.
// - Line 862: processNextPendingMoonLoad limits construction to one moon per frame.
// - Lines 878-880: a new moon subtree is registered and positioned without recursive lookup.
// - Line 888: updateSatelliteOrbitVisibility fades already-loaded systems into view.
//
// World scale, camera, and animation:
// - Line 1107: starfieldSideLength controls the skybox diameter basis.
// - Line 1109: cameraSpawnPosition controls the starting camera position.
// - Line 1110: kilometersPerAstronomicalUnit converts AU/s and kilometer data.
// - Lines 1111-1114: moon visibility, fade, preload, and unload distances.
// - Line 1115: moonOrbitSegmentCount controls lazy moon orbit-ring cost.
// - Line 1116: minimumRenderedMoonRadius controls the smallest visible moon geometry.
// - Line 1118: astronomicalUnitScale defines one simulation unit as one AU.
// - Line 1119: sunRadius controls the Sun and placeholder-star radius.
// - Line 1120: sunRotationDuration controls the Sun's rotation period.
// - Lines 1287-1289: fieldOfView, zNear, and zFar control the camera lens and clipping.
// - Line 1302: applySimulationTime updates orbit/spin nodes through the registry.
// - Line 1343: moveSkySphere updates the cached skybox node directly.
// - Line 1835: angle(for:duration:) converts elapsed seconds into precise rotation.
//
// Scene destinations, skybox, and stars:
// - Line 1151: coreNavigationObjects defines Solar System lock and adaptive-speed bodies.
// - Line 1167: navigationObjects(using:) builds runtime navigation from cached nodes.
// - Line 1199: objectNames(for:) controls each destination's side-menu entries.
// - Line 1212: moonNames(for:) supplies staged satellite loading.
// - Line 1347: makeScene(for:) creates the selected independent system scene.
// - Line 1379: skyTexture(size:stars:) controls sky resolution and star count.
// - Line 1407: addPlaceholderStarSystem is the extension point for accurate future systems.
//
// Sun and lighting:
// - Lines 1427-1428: placeholder-star light falloff.
// - Lines 1452-1454: Solar System Sun intensity and light falloff.
//
// Orbits and planet data:
// - Line 1234: satelliteMoons starts the editable real-scale moon data table.
// - Lines 1506-1539: full-system loading, single-moon loading, removal, and moon construction.
// - Line 1560: moonGeometry.segmentCount controls moon sphere smoothness.
// - Line 1575: addOrbitRing's default segment count controls planet-ring smoothness.
// - Line 1671: sharedMoonSurfaceMaterial controls the cached moon material and 512px texture.
// - Lines 1795-1803: planet entries control real sizes, distances, tilts, and periods.
// - Line 1822: au(_:) converts moon kilometers into simulation AU.
// - Line 1829: days(_:) converts moon periods into seconds.
// - Line 1932: the Moon texture case controls procedural crater details.
//
// Texture caches:
// - Line 1878: bodyTextureCache retains generated Sun, planet, and moon textures across Reset.
// - Line 1880: bodyTexture(named:size:) controls body texture generation and cache keys.
// - Line 2106: skyTextureCache retains the expensive generated star field.
// - Line 2108: skyTexture(size:stars:) controls sky cache keys and platform rendering.
