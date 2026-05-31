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

    var body: some View {
        ZStack {
            // The SceneKit view owns the entire interactive 3D experience.
            // SwiftUI is only used here as the app shell and lightweight title overlay.
            StarfieldSceneView(
                resetID: resetID,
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
                    Text("Solar System")
                        .font(.largeTitle).bold()
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.6), radius: 8, x: 0, y: 2)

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
                            ForEach(StarfieldSceneFactory.objectNames, id: \.self) { name in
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
    let timeAcceleration: CGFloat
    let lockedObjectName: String?
    @Binding var simulationElapsedSeconds: TimeInterval
    @Binding var cameraSpeedAUPerSecond: CGFloat

    func makeUIView(context: Context) -> SCNView {
        // Create the SceneKit view, attach the generated scene, and enable
        // SceneKit's built-in camera controls for UIKit platforms.
        let scnView = InteractiveSCNView_iOS()
        let scene = StarfieldSceneFactory.makeScene()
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
        interactiveView.resetSimulationIfNeeded(resetID: resetID)
        interactiveView.applyTimeAcceleration(timeAcceleration)
        StarfieldSceneFactory.applySimulationTime(simulationElapsedSeconds, to: uiView.scene)
    }
}

final class InteractiveSCNView_iOS: SCNView {
    // This camera reference is moved by the iOS key-command handlers below.
    weak var navigationCamera: SCNNode?
    private var currentResetID: Int?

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

    func resetSimulationIfNeeded(resetID: Int) {
        // SwiftUI may call updateUIView often. This guard makes reset happen
        // only when the button has actually requested a new simulation state.
        guard currentResetID != resetID else { return }
        currentResetID = resetID

        let scene = StarfieldSceneFactory.makeScene()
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
        scnView.simulationTickHandler = { realElapsedSeconds in
            DispatchQueue.main.async {
                simulationElapsedSeconds += realElapsedSeconds * Double(timeAcceleration)
            }
        }
        scnView.resetSimulationIfNeeded(resetID: resetID)
        scnView.applyTimeAcceleration(timeAcceleration)
        scnView.applySimulationTime(simulationElapsedSeconds)
        scnView.setLockedObjectName(lockedObjectName)
        return scnView
    }

    func updateNSView(_ nsView: InteractiveSCNView_macOS, context: Context) {
        // SwiftUI calls this whenever resetID changes. The view owns the actual
        // SceneKit rebuild so camera state, key state, and animations reset
        // together in one place.
        nsView.resetSimulationIfNeeded(resetID: resetID)
        nsView.applyTimeAcceleration(timeAcceleration)
        nsView.applySimulationTime(simulationElapsedSeconds)
        nsView.setLockedObjectName(lockedObjectName)
        nsView.speedUpdateHandler = { speed in
            DispatchQueue.main.async {
                cameraSpeedAUPerSecond = speed
            }
        }
        nsView.simulationTickHandler = { realElapsedSeconds in
            DispatchQueue.main.async {
                simulationElapsedSeconds += realElapsedSeconds * Double(timeAcceleration)
            }
        }
    }
}

final class InteractiveSCNView_macOS: SCNView {
    // MARK: Camera State
    // These properties track the active camera, mouse-look rotation, currently
    // pressed movement keys, and a timer that updates movement every frame.
    weak var navigationCamera: SCNNode?
    var speedUpdateHandler: ((CGFloat) -> Void)?
    var simulationTickHandler: ((TimeInterval) -> Void)?
    private var lastDragLocation: CGPoint?
    private var yaw: CGFloat = 0
    private var pitch: CGFloat = 0
    private var pressedKeys = Set<UInt16>()
    private var keyboardMonitor: Any?
    private var movementTimer: Timer?
    private var lastFrameTime = Date()
    private var currentResetID: Int?
    private var forwardLockTargetName: String?
    private var lockedCameraOffset: SCNVector3?
    private var currentTimeAcceleration: CGFloat = 1
    private var lastCameraSpeedPosition: SCNVector3?
    private var loadedMoonParentNames: Set<String> = ["Earth"]
    private var currentSimulationElapsedSeconds: TimeInterval = 0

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
        static let markerScalePerDistance: CGFloat = 0.0052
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
    func resetSimulationIfNeeded(resetID: Int) {
        guard currentResetID != resetID else { return }
        currentResetID = resetID

        pressedKeys.removeAll()
        forwardLockTargetName = nil
        lockedCameraOffset = nil
        lastCameraSpeedPosition = nil
        loadedMoonParentNames = ["Earth"]
        lastDragLocation = nil
        yaw = 0
        pitch = 0
        lastFrameTime = Date()

        let scene = StarfieldSceneFactory.makeScene()
        self.scene = scene
        backgroundColor = .black
        allowsCameraControl = false
        isPlaying = true
        antialiasingMode = .multisampling4X

        let cameraNode = StarfieldSceneFactory.makeCameraNode()
        scene.rootNode.addChildNode(cameraNode)
        pointOfView = cameraNode
        navigationCamera = cameraNode
        StarfieldSceneFactory.moveSkySphere(in: scene, to: cameraNode.position)
        applyTimeAcceleration(currentTimeAcceleration)
    }

    func applyTimeAcceleration(_ factor: CGFloat) {
        currentTimeAcceleration = min(max(factor, 1), 1_000_000_000)
        StarfieldSceneFactory.applyTimeAcceleration(currentTimeAcceleration, to: scene)
    }

    func applySimulationTime(_ elapsedSeconds: TimeInterval) {
        currentSimulationElapsedSeconds = elapsedSeconds
        StarfieldSceneFactory.applySimulationTime(elapsedSeconds, to: scene)
    }

    func setLockedObjectName(_ objectName: String?) {
        guard forwardLockTargetName != objectName else { return }

        if let previousName = forwardLockTargetName,
           let markerNode = scene?.rootNode.childNode(withName: "\(previousName) Distance Marker", recursively: true) {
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
        simulationTickHandler?(deltaTime)
        let previousCameraPosition = lastCameraSpeedPosition

        if let cam = navigationCamera {
            updateLockedCameraPosition()
            updateLoadedSatelliteSystems(cameraPosition: cam.presentation.position)
            updateDistanceMarkers(cameraPosition: cam.presentation.position)
            updateSatelliteOrbitVisibility(cameraPosition: cam.presentation.position)
            updateLockedCameraAim()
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
        guard let scene else { return }

        for object in StarfieldSceneFactory.navigationObjects(in: scene) {
            guard
                let bodyNode = scene.rootNode.childNode(withName: object.nodeName, recursively: true),
                let markerNode = scene.rootNode.childNode(withName: object.markerNodeName, recursively: true)
            else { continue }

            let bodyPosition = bodyNode.presentation.worldPosition
            let distance = max(distanceBetween(cameraPosition, bodyPosition), 0.001)
            let surfaceDistance = max(distance - object.radius, 0)
            if let visibilityDistance = object.markerVisibilitySurfaceDistance {
                markerNode.opacity = surfaceDistance <= visibilityDistance ? 1 : 0
            } else {
                markerNode.opacity = 1
            }
            let markerScale = distance * DistanceMarkerTuning.markerScalePerDistance
            markerNode.scale = SCNVector3(markerScale, markerScale, markerScale)
            updateMarkerColor(markerNode, locked: forwardLockTargetName == object.nodeName)
        }
    }

    private func updateLoadedSatelliteSystems(cameraPosition: SCNVector3) {
        // Non-Earth moon systems are loaded only while the camera is near
        // their parent planet. This keeps distant planets cheap to render and
        // avoids thousands of invisible moon-ring line segments at launch.
        guard let scene else { return }

        for parentName in StarfieldSceneFactory.lazyMoonParentNames {
            guard let parentNode = scene.rootNode.childNode(withName: parentName, recursively: true) else { continue }
            let distanceToParent = distanceBetween(cameraPosition, parentNode.presentation.worldPosition)

            if distanceToParent <= StarfieldSceneFactory.satelliteLoadDistance {
                if !loadedMoonParentNames.contains(parentName) {
                    StarfieldSceneFactory.addMoons(for: parentName, to: parentNode)
                    StarfieldSceneFactory.applySimulationTime(currentSimulationElapsedSeconds, to: scene)
                    loadedMoonParentNames.insert(parentName)
                }
            } else if distanceToParent > StarfieldSceneFactory.satelliteUnloadDistance,
                      loadedMoonParentNames.contains(parentName) {
                StarfieldSceneFactory.removeMoons(for: parentName, from: parentNode)
                loadedMoonParentNames.remove(parentName)
            }
        }
    }

    private func updateSatelliteOrbitVisibility(cameraPosition: SCNVector3) {
        // Moon orbit guides are useful only when the user is near the planet
        // they belong to. Keeping them hidden at solar-system scale prevents
        // the outer planet systems from turning into dense unreadable rings.
        guard let scene else { return }

        for moon in StarfieldSceneFactory.satelliteMoons {
            guard
                let parentNode = scene.rootNode.childNode(withName: moon.parentName, recursively: true),
                let ringNode = scene.rootNode.childNode(withName: moon.orbitRingName, recursively: true)
            else { continue }

            let distanceToParent = distanceBetween(cameraPosition, parentNode.presentation.worldPosition)
            ringNode.opacity = distanceToParent <= StarfieldSceneFactory.satelliteOrbitVisibilityDistance ? 1 : 0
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
        cam.position = SCNVector3(
            cam.position.x + direction.x * distance,
            cam.position.y + direction.y * distance,
            cam.position.z + direction.z * distance
        )

        // The sky sphere moves at the same rate as the camera, so the viewer
        // can fly forever without reaching or clipping through the skybox edge.
        StarfieldSceneFactory.moveSkySphere(in: scene, to: cam.position)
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
    static let satelliteLoadDistance: CGFloat = 0.5
    static let satelliteUnloadDistance: CGFloat = 0.75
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
        [NavigationObject(nodeName: "Sun", radius: sunRadius, markerVisibilitySurfaceDistance: nil)] +
            Planet.modelPlanets.map { NavigationObject(nodeName: $0.name, radius: $0.visualRadius, markerVisibilitySurfaceDistance: nil) } +
            earthMoons.map {
                NavigationObject(
                    nodeName: $0.name,
                    radius: $0.radius,
                    markerVisibilitySurfaceDistance: nil
                )
            }
    }

    static func navigationObjects(in scene: SCNScene) -> [NavigationObject] {
        // Runtime navigation includes the always-present Sun, planets, and
        // Earth's Moon, plus any lazily loaded moon nodes that currently exist
        // near the camera. Unloaded moons are not searched or considered for
        // speed, which avoids paying for objects that are not in the scene.
        coreNavigationObjects + lazyMoons.compactMap { moon in
            guard scene.rootNode.childNode(withName: moon.name, recursively: true) != nil else { return nil }
            return NavigationObject(
                nodeName: moon.name,
                radius: moon.radius,
                markerVisibilitySurfaceDistance: nil
            )
        }
    }

    static var objectNames: [String] {
        // SwiftUI uses this list to build the lock-on side menu. It stays
        // intentionally small so the UI remains usable after adding many
        // lazily loaded moons to the 3D scene.
        coreNavigationObjects.map(\.nodeName)
    }

    static var lazyMoonParentNames: [String] {
        Array(Set(lazyMoons.map(\.parentName))).sorted()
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

    static func applySimulationTime(_ elapsedSeconds: TimeInterval, to scene: SCNScene?) {
        guard let scene else { return }

        if let sun = scene.rootNode.childNode(withName: "Sun", recursively: true) {
            sun.eulerAngles.y = angle(for: elapsedSeconds, duration: sunRotationDuration)
        }

        for planet in Planet.modelPlanets {
            scene.rootNode
                .childNode(withName: "\(planet.name) Orbit Spinner", recursively: true)?
                .eulerAngles.y = angle(for: elapsedSeconds, duration: planet.orbitDuration)

            if let planetNode = scene.rootNode.childNode(withName: planet.name, recursively: true) {
                planetNode.eulerAngles = SCNVector3(0, angle(for: elapsedSeconds, duration: planet.rotationDuration), planet.axialTilt)
            }
        }

        for moon in satelliteMoons {
            scene.rootNode
                .childNode(withName: moon.orbitSpinnerName, recursively: true)?
                .eulerAngles.y = angle(for: elapsedSeconds, duration: moon.orbitDuration)

            if let moonNode = scene.rootNode.childNode(withName: moon.name, recursively: true) {
                moonNode.eulerAngles = SCNVector3(0, angle(for: elapsedSeconds, duration: moon.rotationDuration), moon.axialTilt)
            }
        }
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

    static func makeScene() -> SCNScene {
        // This is the root of the whole 3D world: background color, lighting,
        // enclosing spherical skybox, and the centered solar-system model.
        let scene = SCNScene()
        scene.background.contents = backgroundColor

        // A low ambient light keeps the shaded side of planets readable while
        // still letting the Sun's point light sell the model's center.
        let lightNode = SCNNode()
        lightNode.light = SCNLight()
        lightNode.light?.type = .ambient
        lightNode.light?.intensity = 120
        scene.rootNode.addChildNode(lightNode)

        addSkySphere(to: scene)
        addSolarSystem(to: scene)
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
            guard planetNode.childNode(withName: "\(moon.name) Tilted Orbit Plane", recursively: false) == nil else { continue }
            addSatelliteMoon(moon, to: planetNode)
        }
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

    private static func addSatelliteMoon(_ moon: PlanetMoon, to planetNode: SCNNode) {
        let moonOrbitPlaneNode = SCNNode()
        moonOrbitPlaneNode.name = "\(moon.name) Tilted Orbit Plane"
        moonOrbitPlaneNode.eulerAngles = moon.orbitTilt
        planetNode.addChildNode(moonOrbitPlaneNode)

        addOrbitRing(
            radius: moon.orbitRadius,
            color: sceneColor(white: 0.75, alpha: 0.65),
            to: moonOrbitPlaneNode,
            name: moon.orbitRingName,
            opacity: 0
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
    }

    private static func addOrbitRing(radius: CGFloat, color: Any, to orbitPlaneNode: SCNNode, name: String = "Orbit Ring", opacity: CGFloat = 1) {
        // The visible orbit is generated from the exact same local-space circle
        // the planet follows: x = cos(t) * radius, z = sin(t) * radius, y = 0.
        // Because this node is added to the same tilted orbitPlaneNode as the
        // animated orbitSpinnerNode, the guide line and planet path match.
        let ringGeometry = orbitPathGeometry(radius: radius, color: color)
        let ringNode = SCNNode(geometry: ringGeometry)
        ringNode.name = name
        ringNode.opacity = opacity
        orbitPlaneNode.addChildNode(ringNode)
    }

    private static func orbitPathGeometry(radius: CGFloat, color: Any) -> SCNGeometry {
        // Build a closed line loop from short line segments. A line loop makes
        // the orbital guide independent of torus orientation, so the rendered
        // ring cannot drift away from the animated planet path.
        let segmentCount = 512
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

    private static func moonSurfaceMaterial() -> SCNMaterial {
        // The Moon uses a separate cratered texture so it reads as a rocky
        // satellite rather than a tiny copy of one of the planets.
        let material = SCNMaterial()
        material.diffuse.contents = bodyTexture(named: "Moon", size: 1024)
        material.specular.contents = sceneColor(white: 0.08)
        material.shininess = 0.12
        return material
    }

    private static func addDistanceMarker(named name: String, radius: CGFloat, to bodyNode: SCNNode) {
        // Markers stay attached to their body and face the camera. The
        // InteractiveSCNView scales them based on camera distance, so the white
        // name remains the same apparent screen size at any range.
        let markerRoot = SCNNode()
        markerRoot.name = "\(name) Distance Marker"
        markerRoot.position = SCNVector3(0, radius + 0.00001, 0)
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
        textNode.scale = SCNVector3(0.24, 0.24, 0.24)
        textNode.position = SCNVector3(0, 0, 0)
        markerRoot.addChildNode(textNode)

        bodyNode.addChildNode(markerRoot)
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
// SwiftUI controls:
// - Line 19: timeAcceleration sets the starting time-speed HUD value.
// - Line 20: isLockMenuOpen controls whether the object lock menu starts open.
// - Line 22: cameraSpeedAUPerSecond stores the speed shown in the top HUD.
// - Line 23: simulationElapsedSeconds stores the accelerated simulation clock offset.
// - Line 25: simulationStartDate sets the clock start at 2026-06-01 00:00:00 UTC.
// - Line 66: the Slower button divides the current time speed by 10.
// - Line 78: the Faster button multiplies time speed by 10 and caps it at 1_000_000_000.
// - Line 104: the speed HUD text converts AU/s into km/s for display.
// - Line 105: the simulation-time HUD text controls the displayed UTC clock.
// - Line 155: formattedSimulationTime controls the clock display format.
// - Line 163: formattedSpeed controls the speed number precision.
// - Line 328: simulationTickHandler starts the continuous SceneKit-driven clock update.
// - Line 353: simulationTickHandler refreshes the clock update after SwiftUI state changes.
// - Line 590: simulationTickHandler receives every movement/render timer delta.
//
// Camera movement and lock behavior:
// - Line 380: loadedMoonParentNames tracks which lazy moon systems are currently in the scene.
// - Line 381: currentSimulationElapsedSeconds stores the time used when a lazy moon system is created.
// - Line 395: asymptoticApproachRatePerSecond controls WASD speed from nearest-object distance.
// - Line 396: scrollNudgeSeconds controls how far each scroll-wheel nudge moves.
// - Line 397: markerClickStandoffMultiplier controls lock-on distance as a multiple of object radius.
// - Line 398: minimumMarkerClickStandoff is the minimum lock-on distance from tiny objects.
//
// Labels and markers:
// - Line 406: markerScalePerDistance controls how large object names appear on screen.
// - Line 703: updateDistanceMarkers documents which labels are always visible versus distance-gated.
// - Line 719: markerVisibilitySurfaceDistance hides any future distance-gated labels until close enough.
// - Line 724: markerScale is calculated from camera distance.
// - Line 730: updateLoadedSatelliteSystems loads/unloads non-Earth moons near parent planets.
// - Line 740: satelliteLoadDistance is checked before creating a moon system.
// - Line 746: satelliteUnloadDistance is checked before removing a moon system.
// - Line 767: satelliteOrbitVisibilityDistance is checked before moon orbit rings appear.
// - Line 1457: markerRoot.position controls how far above the object each name sits.
// - Line 1475: textNode.scale controls the base 3D size of each object name.
//
// World scale, camera, and animation:
// - Line 962: starfieldSideLength controls the overall skybox diameter basis.
// - Line 964: cameraSpawnPosition controls the starting camera position.
// - Line 965: kilometersPerAstronomicalUnit converts AU/s into km/s and moon data into AU units.
// - Line 966: satelliteOrbitVisibilityDistance controls how close the camera must be to a parent planet before its moon orbit rings appear.
// - Line 967: satelliteLoadDistance controls when non-Earth moons are created.
// - Line 968: satelliteUnloadDistance controls when non-Earth moons are removed.
// - Line 969: minimumRenderedMoonRadius controls the smallest rendered moon body for visibility.
// - Line 971: astronomicalUnitScale defines the AU-to-simulation-unit scale.
// - Line 972: sunRadius controls the Sun's true-scale visual radius.
// - Line 973: sunRotationDuration controls how quickly the Sun rotates.
// - Line 1113: camera fieldOfView controls how wide the camera lens feels.
// - Line 1114: camera zNear controls the nearest render distance.
// - Line 1115: camera zFar controls the farthest render distance.
//
// Time and orbital placement:
// - Line 1128: applySimulationTime places every orbit/spin from absolute elapsed simulation time.
// - Line 1132: Sun rotation angle is derived from elapsed simulation time.
// - Line 1138: planet orbit angles are derived from elapsed simulation time.
// - Line 1141: planet spin angles are derived from elapsed simulation time.
// - Line 1148: moon orbit angles are derived from elapsed simulation time.
// - Line 1151: moon spin angles are derived from elapsed simulation time.
// - Line 1554: angle(for:duration:) converts elapsed seconds into a precise rotation angle.
//
// Skybox and stars:
// - Line 1193: skyTexture(size:stars:) controls sky texture resolution and star count.
// - Line 1814: skyTexture forwards the star count and hue shift to the renderers.
//
// Sun and lighting:
// - Line 1236: sunLight.intensity controls the Sun light brightness.
// - Line 1237: attenuationStartDistance controls where Sun light falloff begins.
// - Line 1238: attenuationEndDistance controls where Sun light fades out.
//
// Orbits and planet data:
// - Line 1003: coreNavigationObjects controls which bodies appear in the side lock menu.
// - Line 1013: Earth's Moon markerVisibilitySurfaceDistance is nil so its label is always visible.
// - Line 1028: lazy moon markerVisibilitySurfaceDistance is nil so labels appear when the moon system loads.
// - Line 1033: objectNames returns only the Sun, planets, and Earth's Moon for the menu.
// - Line 1040: lazyMoonParentNames controls which parent planets can load moons on demand.
// - Line 1060: satelliteMoons starts the editable moon data table.
// - Lines 1062-1105: moon entries control each modeled moon's parent, radius, orbital radius, orbit duration, rotation duration, tilt, and axial tilt.
// - Line 1290: addMoons attaches moon systems to their parent planet.
// - Line 1300: removeMoons removes lazy moon systems when the camera is far away.
// - Line 1329: minimumRenderedMoonRadius is applied to tiny moon bodies when their geometry is created.
// - Line 1344: addOrbitRing controls orbit-ring node naming and starting opacity.
// - Line 1360: orbit segmentCount controls orbit-ring smoothness.
// - Lines 1515-1522: planet entries control each planet's orbit radius, visual radius, colors, tilt, orbit duration, rotation duration, and optional ring.
// - Line 1520: Saturn's PlanetaryRing controls ring radius, thickness, tilt, and color.
// - Line 1521: Uranus's PlanetaryRing controls ring radius, thickness, tilt, and color.
// - Line 1541: au(_:) converts moon kilometer measurements into simulation AU.
// - Line 1548: days(_:) converts moon orbital periods from days into seconds.
//
// Moon materials:
// - Line 1330: moonGeometry.segmentCount controls moon sphere smoothness.
// - Line 1441: moonSurfaceMaterial controls all moon materials.
// - Line 1640: the Moon texture case controls generated cratered lunar details.
