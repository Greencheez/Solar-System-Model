import SwiftUI
import SceneKit

struct InfoArchiveView: View {
    let onClose: () -> Void
    @State private var selectedID: String
    @State private var expandedSystems: Set<String>
    @State private var isSidebarVisible = true

    init(initialSystem: StarSystem, onClose: @escaping () -> Void) {
        self.onClose = onClose
        let system = InfoArchive.system(for: initialSystem) ?? InfoArchive.systems[0]
        _selectedID = State(initialValue: system.objects.first?.id ?? system.id)
        _expandedSystems = State(initialValue: [system.id])
    }

    private var selectedObject: ArchiveObject? {
        InfoArchive.object(withID: selectedID)
    }

    static func archivedObjectNames(for starSystem: StarSystem) -> Set<String> {
        guard let system = InfoArchive.system(for: starSystem) else { return [] }
        return Set(system.objects.flatMap { object in
            [object.name] + object.children.map(\.name)
        })
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button {
                    isSidebarVisible.toggle()
                } label: {
                    Image(systemName: "sidebar.left")
                        .frame(width: 28, height: 24)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(isSidebarVisible ? "Hide archive sidebar" : "Show archive sidebar")
                .help(isSidebarVisible ? "Hide archive sidebar" : "Show archive sidebar")

                Text("Object Archive")
                    .font(.headline)
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title2)
                        .symbolRenderingMode(.hierarchical)
                        .frame(width: 30, height: 30)
                }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Close Object Archive")
                    .help("Close Object Archive")
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 14)
            .frame(height: 48)
            .background(Color(white: 0.09))
            .overlay(alignment: .bottom) { Divider() }
            .foregroundStyle(.white)
            .zIndex(2)

            HStack(spacing: 0) {
                if isSidebarVisible {
                    archiveSidebar
                        .frame(width: 275)

                    Divider()
                        .overlay(.white.opacity(0.2))
                }

                archiveDetail
            }
            .transaction { transaction in
                transaction.animation = nil
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
    }

    @ViewBuilder
    private var archiveDetail: some View {
        if let selectedObject {
            ArchiveObjectDetail(object: selectedObject)
        } else {
            ContentUnavailableView(
                "Choose an object",
                systemImage: "sparkles",
                description: Text("Select a star, planet, or moon from the archive.")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black)
            .foregroundStyle(.white)
        }
    }

    private var archiveSidebar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "archivebox.fill")
                    .font(.title2)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Object Archive").font(.headline)
                    Text("Systems, worlds, and moons")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(16)

            Divider()

            List {
                ForEach(InfoArchive.systems) { system in
                    DisclosureGroup(
                        isExpanded: Binding(
                            get: { expandedSystems.contains(system.id) },
                            set: { isExpanded in
                                if isExpanded { expandedSystems.insert(system.id) }
                                else { expandedSystems.remove(system.id) }
                            }
                        )
                    ) {
                        ForEach(system.objects) { object in
                            archiveRow(object, level: 0)
                            ForEach(object.children) { child in
                                archiveRow(child, level: 1)
                            }
                        }
                    } label: {
                        Label(system.name, systemImage: "folder.fill")
                            .font(.headline)
                    }
                }
            }
            .listStyle(.sidebar)
        }
    }

    private func archiveRow(_ object: ArchiveObject, level: Int) -> some View {
        Button {
            selectedID = object.id
        } label: {
            HStack(spacing: 8) {
                Image(systemName: object.kind.symbol)
                    .foregroundStyle(object.tint.color)
                    .frame(width: 18)
                Text(object.name)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.leading, CGFloat(level) * 18)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(
            selectedID == object.id
                ? Color.accentColor.opacity(0.28)
                : Color.clear
        )
    }
}

private struct ArchiveObjectDetail: View {
    let object: ArchiveObject

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 18) {
                RotatingArchiveModel(object: object)
                    .id(object.id)
                    .frame(minWidth: 310, minHeight: 420)

                VStack(spacing: 5) {
                    Text(object.name + (object.usesGeneratedOrBorrowedTexture ? "*" : ""))
                        .font(.largeTitle.bold())
                    Text(object.kind.title.uppercased())
                        .font(.caption.bold())
                        .tracking(1.5)
                        .foregroundStyle(object.tint.color)
                    if object.usesGeneratedOrBorrowedTexture {
                        Text("* Generated or non-object-specific surface texture")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(28)
            .frame(minWidth: 360, idealWidth: 420, maxWidth: 470)
            .background(Color.black)

            Divider().overlay(.white.opacity(0.2))

            VStack(alignment: .leading, spacing: 22) {
                LazyVGrid(
                    columns: [GridItem(.flexible()), GridItem(.flexible())],
                    alignment: .leading,
                    spacing: 12
                ) {
                    ForEach(object.facts) { fact in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(fact.label.uppercased())
                                .font(.caption2.bold())
                                .tracking(0.8)
                                .foregroundStyle(.secondary)
                            Text(fact.value)
                                .font(.headline)
                                .textSelection(.enabled)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text(object.name)
                        .font(.title2.bold())
                    ScrollView {
                        Text(object.description)
                            .font(.body)
                            .lineSpacing(6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    .frame(maxHeight: .infinity)
                    .padding(16)
                    .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
                }
                .frame(maxHeight: .infinity)
            }
            .padding(28)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(white: 0.055))
        }
        .foregroundStyle(.white)
    }
}

private struct RotatingArchiveModel: View {
    let object: ArchiveObject
    private let scene: SCNScene

    init(object: ArchiveObject) {
        self.object = object
        self.scene = Self.makeScene(for: object)
    }

    var body: some View {
        SceneView(
            scene: scene,
            pointOfView: scene.rootNode.childNode(withName: "Archive Camera", recursively: true),
            options: [.allowsCameraControl, .autoenablesDefaultLighting]
        )
        .background(Color.black)
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .overlay {
            RoundedRectangle(cornerRadius: 18)
                .stroke(.white.opacity(0.2), lineWidth: 1)
        }
    }

    private static func makeScene(for object: ArchiveObject) -> SCNScene {
        let scene = SCNScene()
        scene.background.contents = NSColor.black

        let root = StarfieldSceneFactory.archivePreviewNode(named: object.name) ?? SCNNode()
        root.name = "Rotating Object"
        // 360 degrees in nine seconds equals the requested 40° per second.
        root.runAction(.repeatForever(.rotateBy(x: 0, y: .pi * 2, z: 0, duration: 9)))
        scene.rootNode.addChildNode(root)

        let camera = SCNNode()
        camera.name = "Archive Camera"
        camera.camera = SCNCamera()
        camera.camera?.fieldOfView = 38
        camera.position = SCNVector3(0, 0.2, object.hasRings ? 5.4 : 4.2)
        scene.rootNode.addChildNode(camera)

        let key = SCNNode()
        key.light = SCNLight()
        key.light?.type = .omni
        key.light?.intensity = 1_250
        key.position = SCNVector3(3, 3, 4)
        scene.rootNode.addChildNode(key)

        let fill = SCNNode()
        fill.light = SCNLight()
        fill.light?.type = .ambient
        fill.light?.intensity = 280
        fill.light?.color = NSColor(calibratedRed: 0.34, green: 0.42, blue: 0.62, alpha: 1)
        scene.rootNode.addChildNode(fill)
        return scene
    }
}

private enum ArchiveObjectKind {
    case star, planet, dwarfPlanet, moon, compactStar, belt

    var title: String {
        switch self {
        case .star: "Star"
        case .planet: "Planet"
        case .dwarfPlanet: "Dwarf Planet"
        case .moon: "Moon"
        case .compactStar: "White Dwarf"
        case .belt: "Asteroid / Debris Belt"
        }
    }

    var symbol: String {
        switch self {
        case .star: "sun.max.fill"
        case .planet: "circle.inset.filled"
        case .dwarfPlanet: "circle.dotted"
        case .moon: "moon.fill"
        case .compactStar: "sparkle"
        case .belt: "circle.hexagongrid.fill"
        }
    }
}

private struct ArchiveTint {
    let red: CGFloat
    let green: CGFloat
    let blue: CGFloat
    var color: Color { Color(red: red, green: green, blue: blue) }
    var nsColor: NSColor { NSColor(calibratedRed: red, green: green, blue: blue, alpha: 1) }
}

private struct ArchiveFact: Identifiable {
    let label: String
    let value: String
    var id: String { label }
}

private struct ArchiveObject: Identifiable {
    let id: String
    let name: String
    let kind: ArchiveObjectKind
    let tint: ArchiveTint
    let facts: [ArchiveFact]
    let description: String
    var children: [ArchiveObject] = []
    var hasRings = false
    var usesGeneratedOrBorrowedTexture = false
}

private struct ArchiveSystem: Identifiable {
    let id: String
    let name: String
    let starSystem: StarSystem
    let objects: [ArchiveObject]
}

private enum InfoArchive {
    static let systems: [ArchiveSystem] = [solar, alphaCentauri, barnards, sirius, epsilonEridani]

    static func system(for starSystem: StarSystem) -> ArchiveSystem? {
        systems.first { $0.starSystem == starSystem }
    }

    static func object(withID id: String) -> ArchiveObject? {
        for system in systems {
            for object in system.objects {
                if object.id == id { return object }
                if let child = object.children.first(where: { $0.id == id }) { return child }
            }
        }
        return nil
    }

    private static func fact(_ label: String, _ value: String) -> ArchiveFact {
        ArchiveFact(label: label, value: value)
    }

    private static func object(
        _ id: String, _ name: String, _ kind: ArchiveObjectKind,
        _ tint: ArchiveTint, _ facts: [ArchiveFact], _ description: String,
        children: [ArchiveObject] = [], rings: Bool = false,
        generatedTexture: Bool = false
    ) -> ArchiveObject {
        ArchiveObject(id: id, name: name, kind: kind, tint: tint, facts: facts,
                      description: description, children: children, hasRings: rings,
                      usesGeneratedOrBorrowedTexture: generatedTexture)
    }

    /// The archive moon list is derived from the renderer's source data so a
    /// moon added to the simulation automatically appears under its parent.
    private static func moonChildren(for parentName: String) -> [ArchiveObject] {
        StarfieldSceneFactory.satelliteMoons
            .filter { $0.parentName == parentName }
            .map { moon in
                let kilometersPerAU = StarfieldSceneFactory.kilometersPerAstronomicalUnit
                let diameterKilometers = moon.radius * 2 * kilometersPerAU
                let distanceKilometers = moon.orbitRadius * kilometersPerAU
                let orbitDays = abs(moon.orbitDuration) / 86_400
                let hasOwnBundledTexture =
                    StarfieldSceneFactory.solarSystemScopeTextureFilenames[moon.name] != nil ||
                    StarfieldSceneFactory.nasaMoonTextureFilenames[moon.name] != nil ||
                    StarfieldSceneFactory.usgsMoonTextureFilenames[moon.name] != nil

                return object(
                    "moon-\(moon.name.lowercased().replacingOccurrences(of: " ", with: "-"))",
                    moon.name,
                    .moon,
                    .init(red: 0.68, green: 0.66, blue: 0.62),
                    [
                        fact("Parent", parentName),
                        fact("Diameter", formattedKilometers(diameterKilometers)),
                        fact("Orbit", String(format: "%.3g days", orbitDays)),
                        fact("Orbital distance", formattedKilometers(distanceKilometers)),
                    ],
                    "\(moon.name) is one of the moons represented in the simulation around \(parentName). Its archive model uses the same radius metadata, surface material, and texture-selection path as the live scene.",
                    generatedTexture: !hasOwnBundledTexture
                )
            }
    }

    private static func formattedKilometers(_ value: CGFloat) -> String {
        if value >= 1_000_000 {
            return String(format: "%.3g million km", value / 1_000_000)
        }
        if value >= 1_000 {
            return String(format: "%.0f km", value)
        }
        return String(format: "%.1f km", value)
    }

    private static let solar = ArchiveSystem(id: "solar", name: "Solar System", starSystem: .solarSystem, objects: [
        object("sun", "Sun", .star, .init(red: 1, green: 0.63, blue: 0.18),
               [fact("Mass", "1.989 × 10³⁰ kg"), fact("Diameter", "1.392 million km"), fact("Type", "G2 V star"), fact("Age", "≈ 4.6 billion years")],
               "The Sun contains nearly all of the Solar System’s mass. Energy produced by nuclear fusion in its core travels outward and ultimately powers the climates and ecosystems of Earth. Its gravity binds the planets, dwarf planets, comets, and countless smaller bodies into one system."),
        object("mercury", "Mercury", .planet, .init(red: 0.55, green: 0.52, blue: 0.48),
               [fact("Mass", "3.301 × 10²³ kg"), fact("Diameter", "4,879 km"), fact("Orbit", "88 days"), fact("Moons", "0")],
               "Mercury is the smallest planet and the closest to the Sun. Its cratered surface records billions of years of impacts, while its unusually large metallic core occupies most of the planet’s interior."),
        object("venus", "Venus", .planet, .init(red: 0.91, green: 0.69, blue: 0.32),
               [fact("Mass", "4.867 × 10²⁴ kg"), fact("Diameter", "12,104 km"), fact("Orbit", "224.7 days"), fact("Moons", "0")],
               "Venus is close to Earth in size but radically different at the surface. A dense carbon-dioxide atmosphere drives an extreme greenhouse effect, and sulfuric-acid clouds hide a volcanic landscape."),
        object("earth", "Earth", .planet, .init(red: 0.18, green: 0.48, blue: 0.88),
               [fact("Mass", "5.972 × 10²⁴ kg"), fact("Diameter", "12,742 km"), fact("Orbit", "365.26 days"), fact("Moons", "1")],
               "Earth is a rocky world with stable surface oceans, an oxygen-rich atmosphere, active plate tectonics, and the only known biosphere. Its magnetic field and atmosphere help shield the surface from charged particles and harmful radiation.",
               children: moonChildren(for: "Earth")),
        object("mars", "Mars", .planet, .init(red: 0.79, green: 0.28, blue: 0.16),
               [fact("Mass", "6.417 × 10²³ kg"), fact("Diameter", "6,779 km"), fact("Orbit", "687 days"), fact("Moons", "2")],
               "Mars is a cold desert world with enormous volcanoes, deep canyons, polar ice, and abundant evidence that liquid water once flowed across its surface.",
               children: moonChildren(for: "Mars")),
        object("jupiter", "Jupiter", .planet, .init(red: 0.79, green: 0.61, blue: 0.43),
               [fact("Mass", "1.898 × 10²⁷ kg"), fact("Diameter", "139,820 km"), fact("Orbit", "11.86 years"), fact("Moons", "Many confirmed")],
               "Jupiter is the largest planet. Its hydrogen-and-helium atmosphere forms belts, storms, and the long-lived Great Red Spot. A powerful magnetic field creates an immense radiation environment.",
               children: moonChildren(for: "Jupiter")),
        object("saturn", "Saturn", .planet, .init(red: 0.86, green: 0.75, blue: 0.48),
               [fact("Mass", "5.683 × 10²⁶ kg"), fact("Diameter", "116,460 km"), fact("Orbit", "29.45 years"), fact("Moons", "Many")],
               "Saturn is a hydrogen-rich giant encircled by an intricate ring system made primarily of water-ice particles. Its atmosphere has powerful winds and a persistent hexagonal jet stream near the north pole.",
               children: moonChildren(for: "Saturn"), rings: true),
        object("uranus", "Uranus", .planet, .init(red: 0.48, green: 0.83, blue: 0.88), [fact("Mass", "8.681 × 10²⁵ kg"), fact("Diameter", "50,724 km"), fact("Orbit", "84 years"), fact("Axial tilt", "97.8°")], "Uranus is an ice giant rotating almost on its side. Methane in its atmosphere absorbs red light and gives the planet its pale blue-green color.", children: moonChildren(for: "Uranus"), rings: true),
        object("neptune", "Neptune", .planet, .init(red: 0.18, green: 0.34, blue: 0.85), [fact("Mass", "1.024 × 10²⁶ kg"), fact("Diameter", "49,244 km"), fact("Orbit", "164.8 years"), fact("Winds", "Up to ≈2,100 km/h")], "Neptune is the most distant major planet. Despite receiving little sunlight, its atmosphere supports the fastest measured planetary winds and changing dark storms.", children: moonChildren(for: "Neptune")),
        object("main-belt", "Main Asteroid Belt", .belt, .init(red: 0.58, green: 0.54, blue: 0.48), [fact("Inner edge", "≈ 2.1 AU"), fact("Outer edge", "≈ 3.3 AU"), fact("Location", "Mars–Jupiter region"), fact("Largest body", "Ceres")], "The main asteroid belt is a broad population of rocky and metallic bodies between Mars and Jupiter. It is not a solid band: the objects are spread across an enormous volume, with orbital gaps and families shaped by resonances and past collisions."),
        object("kuiper-belt", "Kuiper Belt", .belt, .init(red: 0.60, green: 0.64, blue: 0.68), [fact("Inner edge", "≈ 30.5 AU"), fact("Outer edge", "≈ 50 AU"), fact("Composition", "Ices and rock"), fact("Region", "Beyond Neptune")], "The Kuiper Belt is a distant reservoir of icy bodies beyond Neptune. It includes dwarf planets and smaller remnants left from the Solar System’s formation, and its structure preserves evidence of the giant planets’ early migration.")
    ])

    private static let alphaCentauri = ArchiveSystem(id: "alpha", name: "Alpha Centauri", starSystem: .alphaCentauri, objects: [
        object("alpha-a", "Alpha Centauri A", .star, .init(red: 1, green: 0.79, blue: 0.46), [fact("Type", "G2 V star"), fact("Mass", "≈ 1.08 Suns"), fact("Distance", "4.37 light-years"), fact("System", "Triple star")], "Alpha Centauri A is the Sun-like primary of the nearest stellar system. It and Alpha Centauri B orbit a shared barycentre.", generatedTexture: true),
        object("alpha-b", "Alpha Centauri B", .star, .init(red: 1, green: 0.58, blue: 0.26), [fact("Type", "K1 V star"), fact("Mass", "≈ 0.91 Suns"), fact("Distance", "4.37 light-years"), fact("Companion", "Alpha Centauri A")], "Alpha Centauri B is a slightly smaller, cooler orange star in a long elliptical orbit with Alpha Centauri A.", generatedTexture: true),
        object(
            "proxima", "Proxima Centauri", .star,
            .init(red: 0.88, green: 0.18, blue: 0.10),
            [fact("Type", "M5.5 V red dwarf"), fact("Mass", "≈ 0.12 Suns"), fact("Distance", "4.25 light-years"), fact("Planets", "2 simulated")],
            "Proxima Centauri is the closest known star to the Sun. It is a magnetically active red dwarf with two confirmed planets represented in the simulation.",
            children: [
                object("proxima-d", "Proxima Centauri d", .planet, .init(red: 0.62, green: 0.49, blue: 0.40), [fact("Visual size", "≈ 0.69 Earth radii"), fact("Orbit", "5.123 days"), fact("Distance from star", "0.02881 AU"), fact("Status", "Confirmed")], "Proxima Centauri d is the innermost simulated planet of Proxima Centauri. It completes a compact orbit in just over five days and is represented with the same catalogued orbital solution used by the live scene.", generatedTexture: true),
                object("proxima-b", "Proxima Centauri b", .planet, .init(red: 0.58, green: 0.34, blue: 0.25), [fact("Minimum mass", "≈ 1.07 Earths"), fact("Orbit", "11.19 days"), fact("Distance from star", "0.0486 AU"), fact("Status", "Confirmed")], "Proxima b is a roughly Earth-mass planet receiving stellar energy comparable in scale to Earth, though its star’s flare activity creates a very different environment.", generatedTexture: true),
            ],
            generatedTexture: true
        )
    ])

    private static let barnards = ArchiveSystem(id: "barnard", name: "Barnard's Star", starSystem: .barnardsStar, objects: [
        object("barnard-star", "Barnard's Star", .star, .init(red: 0.86, green: 0.20, blue: 0.12), [fact("Type", "M4 V red dwarf"), fact("Mass", "≈ 0.16 Suns"), fact("Distance", "≈ 6 light-years"), fact("Age", "≈ 10 billion years")], "Barnard’s Star is a nearby, old red dwarf notable for its exceptionally large apparent motion across Earth’s sky.", generatedTexture: true),
        object("barnard-d", "Barnard d", .planet, .init(red: 0.66, green: 0.50, blue: 0.39), [fact("Visual size", "≈ 0.69 Earth radii"), fact("Orbit", "2.340 days"), fact("Distance from star", "0.0188 AU"), fact("Eccentricity", "≈ 0.04")], "Barnard d is the innermost of the four compact planets represented around Barnard’s Star. Its archive model and orbital facts use the same catalog entry as the simulation.", generatedTexture: true),
        object("barnard-b", "Barnard b", .planet, .init(red: 0.52, green: 0.39, blue: 0.30), [fact("Minimum mass", "Sub-Earth"), fact("Orbit", "≈ 3.15 days"), fact("Distance from star", "0.0229 AU"), fact("Environment", "Hot")], "Barnard b is a close-orbiting, low-mass planet in the compact planetary architecture reported around Barnard’s Star.", generatedTexture: true),
        object("barnard-c", "Barnard c", .planet, .init(red: 0.60, green: 0.47, blue: 0.39), [fact("Visual size", "≈ 0.74 Earth radii"), fact("Orbit", "4.124 days"), fact("Distance from star", "0.0274 AU"), fact("Eccentricity", "≈ 0.08")], "Barnard c is the third simulated planet outward in Barnard’s Star’s tightly packed system. It is a sub-Earth-scale world on a little over a four-day orbit.", generatedTexture: true),
        object("barnard-e", "Barnard e", .planet, .init(red: 0.50, green: 0.42, blue: 0.38), [fact("Visual size", "≈ 0.64 Earth radii"), fact("Orbit", "6.739 days"), fact("Distance from star", "0.0381 AU"), fact("Eccentricity", "≈ 0.04")], "Barnard e is the outermost of the four close-in planets represented in the simulation. Even so, it completes an orbit in less than seven days.", generatedTexture: true)
    ])

    private static let sirius = ArchiveSystem(id: "sirius", name: "Sirius", starSystem: .sirius, objects: [
        object("sirius-a", "Sirius A", .star, .init(red: 0.72, green: 0.83, blue: 1), [fact("Type", "A1 V star"), fact("Mass", "≈ 2.06 Suns"), fact("Distance", "8.6 light-years"), fact("Luminosity", "≈ 25 Suns")], "Sirius A is the brightest star in Earth’s night sky. It is a hot, luminous main-sequence star accompanied by a white dwarf.", generatedTexture: true),
        object("sirius-b", "Sirius B", .compactStar, .init(red: 0.80, green: 0.88, blue: 1), [fact("Type", "White dwarf"), fact("Mass", "≈ 1.02 Suns"), fact("Diameter", "≈ 12,000 km"), fact("Orbit", "≈ 50 years")], "Sirius B packs roughly the Sun’s mass into a body about the size of Earth. It is the exposed dense remnant of a star that exhausted its nuclear fuel.", generatedTexture: true)
    ])

    private static let epsilonEridani = ArchiveSystem(id: "epsilon", name: "Epsilon Eridani", starSystem: .epsilonEridani, objects: [
        object("epsilon-star", "Epsilon Eridani", .star, .init(red: 1, green: 0.63, blue: 0.30), [fact("Type", "K2 V star"), fact("Mass", "≈ 0.82 Suns"), fact("Distance", "10.5 light-years"), fact("Age", "Young star")], "Epsilon Eridani is a nearby young orange dwarf surrounded by a structured debris system. Its youth, proximity, and planet make it an important laboratory for studying planetary-system evolution.", generatedTexture: true),
        object("epsilon-b", "Epsilon Eridani b", .planet, .init(red: 0.75, green: 0.59, blue: 0.40), [fact("Type", "Gas giant"), fact("Orbit", "≈ 7.3 years"), fact("Semi-major axis", "≈ 3.53 AU"), fact("Eccentricity", "≈ 0.06")], "Epsilon Eridani b is a giant planet orbiting inside the system’s broad debris architecture. Its gravitational influence may help shape nearby material.", generatedTexture: true),
        object("epsilon-inner-belt", "Epsilon Eridani Inner Belt", .belt, .init(red: 0.67, green: 0.57, blue: 0.43), [fact("Inner edge", "≈ 2.5 AU"), fact("Outer edge", "≈ 3.5 AU"), fact("Plane", "Inclined ≈ 33.7°"), fact("Type", "Warm debris belt")], "The modeled inner belt is a warm debris population close to Epsilon Eridani b. It represents dust and collisional material in the inner part of the system’s measured debris architecture."),
        object("epsilon-middle-belt", "Epsilon Eridani Intermediate Belt", .belt, .init(red: 0.58, green: 0.57, blue: 0.54), [fact("Inner edge", "≈ 18 AU"), fact("Outer edge", "≈ 22 AU"), fact("Plane", "Inclined ≈ 33.7°"), fact("Type", "Intermediate debris")], "The intermediate belt represents the system’s unresolved mid-distance debris component between the giant planet’s orbit and the broad outer ring."),
        object("epsilon-outer-ring", "Epsilon Eridani Outer Comet Ring", .belt, .init(red: 0.58, green: 0.64, blue: 0.70), [fact("Inner edge", "≈ 64.35 AU"), fact("Outer edge", "≈ 74.85 AU"), fact("Center", "≈ 69.6 AU"), fact("Type", "Cold comet ring")], "The outer comet ring is Epsilon Eridani’s broad cold debris structure. Its modeled limits correspond to the measured half-maximum edges of the outer disc, shown in the same adopted orbital plane as the system’s other debris components.")
    ])
}
