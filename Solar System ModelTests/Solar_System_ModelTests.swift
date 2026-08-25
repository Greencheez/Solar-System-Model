//
//  Solar_System_ModelTests.swift
//  Solar System ModelTests
//
//  Created by Asher Ciobo on 29/03/2026.
//

import Testing
import Foundation
import SceneKit
import simd
#if canImport(AppKit)
import AppKit
#endif
@testable import Solar_System_Model

struct Solar_System_ModelTests {

    @Test func missionReplayMenuIsAlphabetized() {
        #expect(
            SimulationMode.replayMissionsAlphabetically.map(\.missionButtonTitle) == [
                "Cassini-Huygens",
                "Mars Curiosity",
                "Voyager 1",
                "Voyager 2",
            ]
        )
    }

    @Test func optionalLightspeedMovementOverridesAdaptiveCameraSpeed() {
        let requestedSpeed = CameraMovementLimits.speedOfLightAUPerSecond * 4

        #expect(
            CameraMovementLimits.applyingLightSpeedMovement(
                to: requestedSpeed,
                isEnabled: true
            ) == CameraMovementLimits.speedOfLightAUPerSecond
        )
        #expect(
            CameraMovementLimits.applyingLightSpeedMovement(
                to: requestedSpeed,
                isEnabled: false
            ) == requestedSpeed
        )
        #expect(
            CameraMovementLimits.applyingLightSpeedMovement(
                to: CameraMovementLimits.speedOfLightAUPerSecond / 10,
                isEnabled: true
            ) == CameraMovementLimits.speedOfLightAUPerSecond
        )
        #expect(
            abs(
                CameraMovementLimits.speedOfLightAUPerSecond * 149_597_870.7 -
                    299_792.458
            ) < 0.001
        )
    }

    @Test func timeWarpSlowsRegularDisplayedSpeedButPreservesLightspeed() {
        let adaptiveSpeed: CGFloat = 0.0125
        let warp: CGFloat = 10_000
        let realSeconds: TimeInterval = 0.25
        let distance = CameraMovementLimits.travelDistance(
            commandedSpeedAUPerSecond: adaptiveSpeed,
            realSeconds: realSeconds,
            timeAcceleration: warp,
            scalesWithTimeAcceleration: false
        )
        #expect(abs(distance - adaptiveSpeed * CGFloat(realSeconds)) < 0.000_001)
        #expect(abs(CameraMovementLimits.simulationSpeed(
            forTravelDistance: distance,
            realSeconds: realSeconds,
            timeAcceleration: warp
        ) - adaptiveSpeed / warp) < 0.000_001)
        #expect(abs(CameraMovementLimits.displayedSimulationSpeed(
            commandedSpeed: adaptiveSpeed,
            timeAcceleration: warp,
            preservesSpeedThroughTimeWarp: false
        ) - adaptiveSpeed / warp) < 0.000_001)

        let lightDistance = CameraMovementLimits.travelDistance(
            commandedSpeedAUPerSecond: CameraMovementLimits.speedOfLightAUPerSecond,
            realSeconds: realSeconds,
            timeAcceleration: warp,
            scalesWithTimeAcceleration: true
        )
        #expect(abs(CameraMovementLimits.simulationSpeed(
            forTravelDistance: lightDistance,
            realSeconds: realSeconds,
            timeAcceleration: warp
        ) - CameraMovementLimits.speedOfLightAUPerSecond) < 0.000_000_001)
        #expect(abs(
            lightDistance / CGFloat(realSeconds) -
                CameraMovementLimits.speedOfLightAUPerSecond * warp
        ) < 0.000_001)
        #expect(CameraMovementLimits.displayedSimulationSpeed(
            commandedSpeed: CameraMovementLimits.speedOfLightAUPerSecond,
            timeAcceleration: warp,
            preservesSpeedThroughTimeWarp: true
        ) == CameraMovementLimits.speedOfLightAUPerSecond)
    }

    @Test func monotonicClockRetainsDelayedHighWarpTime() {
        let advanced = CameraMovementLimits.advancedSimulationElapsedTime(
            current: 120,
            monotonicRealDelta: 0.25,
            timeAcceleration: 100_000_000,
            isPaused: false
        )
        #expect(advanced == 25_000_120)
        #expect(CameraMovementLimits.advancedSimulationElapsedTime(
            current: advanced,
            monotonicRealDelta: 10,
            timeAcceleration: 100_000_000,
            isPaused: true
        ) == advanced)
    }

    @Test func lockOnStandoffIsTenObjectRadii() {
        for radius: CGFloat in [0.000_003, 0.000_042_587, 0.004_650_47] {
            #expect(CameraMovementLimits.lockStandoff(for: radius) == radius * 10)
        }
    }

    @Test func lockedMovementChangesOnlyTheTargetRelativeOffset() {
        let initial = SCNVector3(2, -3, 4)
        let translated = CameraMovementLimits.translatedLockOffset(
            initial,
            direction: SCNVector3(0.5, 0.25, -1),
            distance: 8
        )
        #expect(translated.x == 6)
        #expect(translated.y == -1)
        #expect(translated.z == -4)
    }

    @Test @MainActor func missionReplaysUseBundledNASASpacecraftModels() throws {
        let expectedResources: [SimulationMode: String] = [
            .voyager1: "Voyager",
            .voyager2: "Voyager",
            .marsCuriosity: "Curiosity",
            .cassiniHuygens: "Cassini-Huygens",
        ]
        #expect(StarfieldSceneFactory.missionSpacecraftModelResourceNames == expectedResources)
        let expectedPhysicalRadiiMeters: [SimulationMode: CGFloat] = [
            .voyager1: 10,
            .voyager2: 10,
            .marsCuriosity: 2.3,
            .cassiniHuygens: 5.5,
        ]
        #expect(
            StarfieldSceneFactory.missionSpacecraftPhysicalRadiusMeters ==
                expectedPhysicalRadiiMeters
        )

        for (mode, resourceName) in expectedResources {
            #expect(Bundle.main.url(forResource: resourceName, withExtension: "usdz") != nil)
            let scene = StarfieldSceneFactory.makeScene(
                for: .solarSystem,
                simulationMode: mode
            )
            let spacecraftName = try #require(mode.spacecraftName)
            let spacecraft = try #require(scene.rootNode.childNode(
                withName: spacecraftName,
                recursively: true
            ))
            let model = try #require(spacecraft.childNode(
                withName: "\(spacecraftName) NASA Model",
                recursively: false
            ))
            #expect(spacecraft.childNode(
                withName: "\(spacecraftName) Model Fallback",
                recursively: true
            ) == nil)

            var geometryCount = 0
            model.enumerateChildNodes { node, _ in
                if node.geometry != nil {
                    geometryCount += 1
                }
            }
            #expect(geometryCount > 0)

            let bounds = spacecraft.boundingBox
            let width = bounds.max.x - bounds.min.x
            let height = bounds.max.y - bounds.min.y
            let depth = bounds.max.z - bounds.min.z
            let renderedRadius = sqrt(width * width + height * height + depth * depth) / 2
            let expectedRadius = StarfieldSceneFactory.missionSpacecraftRenderedRadius(for: mode)
            #expect(abs(renderedRadius - expectedRadius) < 0.000_000_000_001)
            #expect(abs(
                expectedRadius * 2 * StarfieldSceneFactory.kilometersPerAstronomicalUnit - 10
            ) < 0.000_001)

            let marker = try #require(scene.rootNode.childNode(
                withName: "\(spacecraftName) Distance Marker",
                recursively: true
            ))
            let markerText = try #require(marker.childNodes.first)
            let textBounds = try #require(markerText.geometry?.boundingBox)
            let rawTextHeight = CGFloat(textBounds.max.y - textBounds.min.y)
            let textHeight = rawTextHeight * markerText.scale.y
            #expect(abs(textHeight - expectedRadius * 0.5) < 0.000_000_000_001)
            let typedMarker = try #require(marker as? DistanceMarkerNode)
            let scaleCompensation = Double(typedMarker.authoredScaleCompensation)
            #expect(scaleCompensation > 1)

            let distance = CameraMovementLimits.lockStandoff(for: expectedRadius)
            let baseDistanceScale = distance * 0.0052 / expectedRadius
            let probeDisplayedHeight = textHeight * baseDistanceScale *
                CGFloat(scaleCompensation)
            let expectedDisplayedHeight = rawTextHeight *
                expectedRadius * 0.24 * baseDistanceScale
            #expect(abs(probeDisplayedHeight - expectedDisplayedHeight) < 0.000_000_000_001)

            let camera = StarfieldSceneFactory.makeCameraNode()
            scene.rootNode.addChildNode(camera)
            let view = InteractiveSCNView_macOS(frame: .zero, options: nil)
            view.scene = scene
            view.navigationCamera = camera
            view.setLockedObjectName(spacecraftName)
            #expect(abs(
                (camera.camera?.zNear ?? 0) -
                    StarfieldSceneFactory.lockedCameraNearPlane(for: expectedRadius)
            ) < 1e-15)
        }
    }

    @Test @MainActor func solarSystemBodiesAndMappedMoonsUseBundledPhotographicTextures() throws {
        let expectedBodies = Set([
            "Sun", "Mercury", "Venus", "Earth", "Moon", "Mars",
            "Jupiter", "Saturn", "Uranus", "Neptune",
        ])
        #expect(Set(StarfieldSceneFactory.solarSystemScopeTextureFilenames.keys) == expectedBodies)

        let expectedNASAMoons = Set([
            "Phobos", "Deimos", "Io", "Europa", "Ganymede", "Callisto",
            "Mimas", "Enceladus", "Tethys", "Dione", "Rhea", "Titan",
            "Iapetus",
        ])
        #expect(Set(StarfieldSceneFactory.nasaMoonTextureFilenames.keys) == expectedNASAMoons)

        let expectedUSGSMoons = Set(["Triton"])
        #expect(Set(StarfieldSceneFactory.usgsMoonTextureFilenames.keys) == expectedUSGSMoons)

        #if canImport(AppKit)
        let scene = StarfieldSceneFactory.makeScene(for: .solarSystem)
        for bodyName in ["Sun", "Mercury", "Venus", "Earth", "Mars", "Jupiter", "Saturn", "Uranus", "Neptune"] {
            let body = try #require(scene.rootNode.childNode(
                withName: bodyName,
                recursively: true
            ))
            let image = try #require(body.geometry?.firstMaterial?.diffuse.contents as? NSImage)
            let representation = try #require(image.representations.first)
            #expect(representation.pixelsWide == 2_048)
            #expect(representation.pixelsHigh == 1_024)
        }

        for moonName in expectedNASAMoons {
            let moon = try #require(scene.rootNode.childNode(
                withName: moonName,
                recursively: true
            ))
            let image = try #require(moon.geometry?.firstMaterial?.diffuse.contents as? NSImage)
            let representation = try #require(image.representations.first)
            #expect(representation.pixelsWide >= 720)
            #expect(representation.pixelsWide == representation.pixelsHigh * 2)
        }

        for moonName in expectedUSGSMoons {
            let moon = try #require(scene.rootNode.childNode(
                withName: moonName,
                recursively: true
            ))
            let image = try #require(moon.geometry?.firstMaterial?.diffuse.contents as? NSImage)
            let representation = try #require(image.representations.first)
            #expect(representation.pixelsWide == 1_024)
            #expect(representation.pixelsHigh == 512)
        }
        #endif
    }

    @Test @MainActor func unresolvedBodiesUseDistinctPredictedSurfaceTextures() throws {
        #if canImport(AppKit)
        let solarScene = StarfieldSceneFactory.makeScene(for: .solarSystem)
        let observedMoonNames = Set(["Moon"])
            .union(StarfieldSceneFactory.nasaMoonTextureFilenames.keys)
            .union(StarfieldSceneFactory.usgsMoonTextureFilenames.keys)
        let predictedMoonNames = Set(StarfieldSceneFactory.satelliteMoons.map(\.name))
            .subtracting(observedMoonNames)
        var predictedMoonImages = Set<ObjectIdentifier>()

        for moonName in predictedMoonNames {
            let moon = try #require(solarScene.rootNode.childNode(
                withName: moonName,
                recursively: true
            ))
            let image = try #require(moon.geometry?.firstMaterial?.diffuse.contents as? NSImage)
            let representation = try #require(image.representations.first)
            #expect(representation.pixelsWide == representation.pixelsHigh * 2)
            predictedMoonImages.insert(ObjectIdentifier(image))
        }
        #expect(predictedMoonImages.count == predictedMoonNames.count)

        for system in StarfieldSceneFactory.cataloguedSystems {
            let scene = StarfieldSceneFactory.makeScene(for: system.starSystem)

            for star in system.stars {
                let node = try #require(scene.rootNode.childNode(
                    withName: star.name,
                    recursively: true
                ))
                let material = try #require(node.geometry?.firstMaterial)
                let diffuse = try #require(material.diffuse.contents as? NSImage)
                let emission = try #require(material.emission.contents as? NSImage)
                let representation = try #require(diffuse.representations.first)
                #expect(representation.pixelsWide == representation.pixelsHigh * 2)
                #expect(diffuse === emission)
                #expect(material.lightingModel == .constant)
            }

            for planet in system.planets {
                let node = try #require(scene.rootNode.childNode(
                    withName: planet.name,
                    recursively: true
                ))
                let image = try #require(node.geometry?.firstMaterial?.diffuse.contents as? NSImage)
                let representation = try #require(image.representations.first)
                #expect(representation.pixelsWide == representation.pixelsHigh * 2)
            }
        }
        #endif
    }

    @Test func predictedOrbitClosesAndReturnsToItsHorizonsState() throws {
        let sample = EphemerisSample(
            julianDayTDB: 2_460_000,
            calendarDateTDB: "test",
            positionAU: SIMD3(1, 0, 0),
            velocityAUPerDay: SIMD3(0, 1, 0)
        )
        let orbit = try #require(PredictedOrbit(sample: sample, gravitationalParameterAU3PerDay2: 1))

        let initialState = orbit.state(at: sample.julianDayTDB)
        #expect(simd_distance(initialState.positionAU, sample.positionAU) < 1e-10)
        #expect(simd_distance(initialState.velocityAUPerDay, sample.velocityAUPerDay) < 1e-10)

        let onePeriodLater = orbit.state(at: sample.julianDayTDB + 2 * .pi)
        #expect(simd_distance(onePeriodLater.positionAU, sample.positionAU) < 1e-9)

        let ring = orbit.ringPositions(sampleCount: 128)
        #expect(ring.count == 129)
        #expect(simd_distance(ring.first!, ring.last!) < 1e-12)
    }

    @Test @MainActor func voyagerReplayPackLoadsAndMatchesEncounterGeometry() throws {
        let store = VoyagerSPICEEphemerisStore.shared
        #expect(store.isAvailable)
        #expect(store.bodies.count == 1)

        let formatter = ISO8601DateFormatter()
        let jupiterEncounter = try #require(
            formatter.date(from: "1979-03-05T12:05:00Z")
        )
        let voyager = try #require(
            store.scenePosition(for: "Voyager 1", date: jupiterEncounter)
        )
        let jupiter = try #require(SolarSystemEphemerisStore.shared.scenePosition(
            for: "Jupiter",
            date: jupiterEncounter
        ))
        let voyagerVector = SIMD3<Double>(
            Double(voyager.x),
            Double(voyager.y),
            Double(voyager.z)
        )
        let jupiterVector = SIMD3<Double>(
            Double(jupiter.x),
            Double(jupiter.y),
            Double(jupiter.z)
        )
        let separationAU = simd_distance(voyagerVector, jupiterVector)
        let separationKilometers = separationAU * 149_597_870.7

        // Direct CSPICE state at this UTC epoch: 348,404.81 km from the
        // Jupiter-system barycenter. Six-hour SPICE sampling plus Hermite
        // interpolation should retain encounter geometry to within 100 km.
        #expect(abs(separationKilometers - 348_404.81) < 100)
    }

    @Test @MainActor func voyagerReplaySceneAddsProbeTrailAndKeepsLiveModeClean() throws {
        let formatter = ISO8601DateFormatter()
        let encounter = try #require(
            formatter.date(from: "1979-03-05T12:05:00Z")
        )
        let store = VoyagerSPICEEphemerisStore.shared
        let replayScene = StarfieldSceneFactory.makeScene(
            for: .solarSystem,
            simulationMode: .voyager1
        )
        StarfieldSceneFactory.applySimulationTime(
            encounter.timeIntervalSince(store.missionStartDate),
            simulationDate: encounter,
            simulationMode: .voyager1,
            to: replayScene
        )

        let probe = replayScene.rootNode.childNode(
            withName: "Voyager 1",
            recursively: true
        )
        let trail = replayScene.rootNode.childNode(
            withName: "Voyager 1 Trail",
            recursively: true
        )
        let trailTip = replayScene.rootNode.childNode(
            withName: "Voyager 1 Trail Tip",
            recursively: true
        )
        #expect(probe?.opacity == 1)
        #expect((trail?.geometry?.elements.first?.primitiveRange.length ?? 0) > 0)
        #expect(trailTip?.geometry != nil)
        #expect(trailTip?.parent === probe)
        #expect(store.trajectoryPositions().count >
            (store.bodies[store.spacecraftName]?.samples.count ?? 0))
        let localTip = store.trailTipPositionsRelativeToSpacecraft(at: encounter)
        #expect(localTip.count == 2)
        let tipEnd = try #require(localTip.last)
        #expect(abs(tipEnd.x) < 1e-15)
        #expect(abs(tipEnd.y) < 1e-15)
        #expect(abs(tipEnd.z) < 1e-15)
        #expect(StarfieldSceneFactory.objectNames(
            for: .solarSystem,
            simulationMode: .voyager1
        ).contains("Voyager 1"))

        let liveScene = StarfieldSceneFactory.makeScene(
            for: .solarSystem,
            simulationMode: .regular
        )
        #expect(liveScene.rootNode.childNode(
            withName: "Voyager 1",
            recursively: true
        ) == nil)
    }

    @Test @MainActor func additionalMissionReplayPacksLoadWithDocumentedCoverage() throws {
        let formatter = ISO8601DateFormatter()
        let missions: [
            (
                store: MissionReplayEphemerisStore,
                start: String,
                stop: String
            )
        ] = [
            (
                MissionReplayStores.voyager2,
                "1977-08-20T15:31:44Z",
                "2035-01-01T00:00:00Z"
            ),
            (
                MissionReplayStores.marsCuriosity,
                "2011-11-26T15:51:06Z",
                "2012-08-06T05:10:45Z"
            ),
            (
                MissionReplayStores.cassiniHuygens,
                "1997-10-15T09:26:08Z",
                "2017-09-15T10:43:59Z"
            ),
        ]

        for mission in missions {
            #expect(mission.store.isAvailable)
            #expect(mission.store.bodies.count == 1)
            let expectedStart = try #require(formatter.date(from: mission.start))
            let expectedStop = try #require(formatter.date(from: mission.stop))
            #expect(abs(
                mission.store.missionStartDate.timeIntervalSince(expectedStart)
            ) < 1)
            #expect(abs(
                mission.store.missionStopDate.timeIntervalSince(expectedStop)
            ) < 1)
            #expect(mission.store.missionStopDate > mission.store.missionStartDate)
        }
    }

    @Test @MainActor func eachAdditionalReplayIsAdditiveAndLockable() throws {
        let modes: [SimulationMode] = [
            .voyager2,
            .marsCuriosity,
            .cassiniHuygens,
        ]

        for mode in modes {
            let store = try #require(mode.replayStore)
            let spacecraftName = try #require(mode.spacecraftName)
            let scene = StarfieldSceneFactory.makeScene(
                for: .solarSystem,
                simulationMode: mode
            )
            let date = store.missionStartDate.addingTimeInterval(
                min(
                    86_400,
                    store.missionStopDate.timeIntervalSince(store.missionStartDate) / 2
                )
            )
            StarfieldSceneFactory.applySimulationTime(
                date.timeIntervalSince(store.missionStartDate),
                simulationDate: date,
                simulationMode: mode,
                to: scene
            )

            #expect(scene.rootNode.childNode(
                withName: spacecraftName,
                recursively: true
            )?.opacity == 1)
            #expect(scene.rootNode.childNode(
                withName: "\(spacecraftName) Trail",
                recursively: true
            ) != nil)
            #expect(scene.rootNode.childNode(
                withName: "\(spacecraftName) Trail Tip",
                recursively: true
            )?.geometry != nil)
            #expect(StarfieldSceneFactory.objectNames(
                for: .solarSystem,
                simulationMode: mode
            ).contains(spacecraftName))

            // Replays are additions to the normal scene, not replacement
            // scenes: planets and both asteroid-belt layers stay present.
            #expect(scene.rootNode.childNode(withName: "Earth", recursively: true) != nil)
            #expect(scene.rootNode.childNode(
                withName: "Main Asteroid Belt Distant Point Cloud",
                recursively: true
            ) != nil)
            #expect(scene.rootNode.childNode(
                withName: "Kuiper Belt Distant Point Cloud",
                recursively: true
            ) != nil)
        }
    }

    @Test @MainActor func distantAsteroidBeltsPreserveTheirProjectedDensity() throws {
        let scene = StarfieldSceneFactory.makeScene(for: .solarSystem)
        for definition in StarfieldSceneFactory.beltDefinitions {
            let node = try #require(scene.rootNode.childNode(
                withName: "\(definition.id) Distant Point Cloud",
                recursively: true
            ))
            let element = try #require(node.geometry?.elements.first)
            #expect(element.pointSize > 0)
            #expect(element.minimumPointScreenSpaceRadius == 1)
            #expect(element.maximumPointScreenSpaceRadius == 1)

            let nearbyAppearance = StarfieldSceneFactory.distantBeltAppearance(
                for: definition,
                cameraDistance: definition.outerRadius
            )
            let twiceAsFarAppearance = StarfieldSceneFactory.distantBeltAppearance(
                for: definition,
                cameraDistance: definition.outerRadius * 2
            )
            let veryFarAppearance = StarfieldSceneFactory.distantBeltAppearance(
                for: definition,
                cameraDistance: definition.outerRadius * 100
            )
            #expect(nearbyAppearance.pointCount == definition.distantPointCount)
            #expect(nearbyAppearance.opacity == 1)
            #expect(abs(twiceAsFarAppearance.pointCount * 4 - definition.distantPointCount) <= 3)
            #expect(veryFarAppearance.pointCount >= definition.distantPointCount / 10)
            #expect(veryFarAppearance.opacity < 0.1)
        }
    }

    @Test @MainActor func replayMoonTrackUsesTheSharedHistoricalDE442State() throws {
        for mode in SimulationMode.replayMissionsAlphabetically {
            let date = try #require(mode.replayStore?.missionStartDate)
            let moonPosition = try #require(SolarSystemEphemerisStore.shared.scenePosition(
                for: "Moon",
                date: date,
                relativeTo: "Earth"
            ))
            let ring = SolarSystemEphemerisStore.shared.orbitRingPositions(
                for: "Moon",
                date: date,
                sampleCount: 2_048
            )
            #expect(ring.count == 2_049)
            let nearestVertexDistance = ring.map { vertex in
                let offset = SIMD3<Double>(
                    Double(vertex.x - moonPosition.x),
                    Double(vertex.y - moonPosition.y),
                    Double(vertex.z - moonPosition.z)
                )
                return simd_length(offset)
            }.min() ?? .infinity
            #expect(nearestVertexDistance < 0.000_01)
        }
    }

    @Test @MainActor func bundledDE442Covers1950Through2650AndMatchesJ2000() throws {
        let store = SolarSystemEphemerisStore.shared
        #expect(store.bundledLoadingError == nil)
        #expect(store.bundledBodies.count == 52)
        let formatter = ISO8601DateFormatter()
        let start = try #require(formatter.date(from: "1950-01-01T00:00:00Z"))
        let stop = try #require(formatter.date(from: "2650-01-24T00:00:00Z"))
        let earthCoverage = try #require(store.bundledBodies["Earth"]?.coverage)
        #expect(earthCoverage.lowerBound == start)
        #expect(earthCoverage.upperBound == stop)

        let epoch = try #require(formatter.date(from: "2000-01-01T00:00:00Z"))
        let earth = try #require(store.state(for: "Earth", date: epoch))
        let officialDE442Position = SIMD3<Double>(
            -0.1685374509222801,
            0.968781070531298,
            -0.000004120467120262844
        )
        let officialDE442Velocity = SIMD3<Double>(
            -0.0172339077618224,
            -0.003007884909151324,
            0.00000003572986108642698
        )
        #expect(simd_distance(earth.positionAU, officialDE442Position) < 1e-12)
        #expect(simd_distance(earth.velocityAUPerDay, officialDE442Velocity) < 1e-12)
    }

    @Test @MainActor func lightweightMoonFallbackIsHorizonsAnchoredAndPrecesses() throws {
        let formatter = ISO8601DateFormatter()
        let anchor = try #require(formatter.date(from: "2000-01-02T00:00:00Z"))
        let later = try #require(formatter.date(from: "2025-01-02T00:00:00Z"))
        let store = SolarSystemEphemerisStore.shared
        let anchorState = try #require(store.state(for: "Io", date: anchor))
        let sourceAnchor = try #require(store.bundledBodies["Io"]?.samples.last)
        #expect(simd_distance(anchorState.positionAU, sourceAnchor.positionAU) < 1e-15)

        let anchorRing = store.orbitRingPositions(for: "Io", date: anchor, sampleCount: 128)
        let laterRing = store.orbitRingPositions(for: "Io", date: later, sampleCount: 128)
        #expect(anchorRing.count == 129)
        #expect(laterRing.count == 129)
        let change = SIMD3<Double>(
            Double(anchorRing[0].x - laterRing[0].x),
            Double(anchorRing[0].y - laterRing[0].y),
            Double(anchorRing[0].z - laterRing[0].z)
        )
        #expect(simd_length(change) > 1e-8)
    }

    @Test @MainActor func everyOuterPlanetHasTenAnchoredMoons() throws {
        let expectedParents = ["Jupiter", "Saturn", "Uranus", "Neptune"]
        let formatter = ISO8601DateFormatter()
        let epoch = try #require(formatter.date(from: "2000-01-01T00:00:00Z"))
        let store = SolarSystemEphemerisStore.shared

        for parent in expectedParents {
            let moons = StarfieldSceneFactory.satelliteMoons.filter {
                $0.parentName == parent
            }
            #expect(moons.count == 10)
            for moon in moons {
                #expect(store.bundledBodies[moon.name] != nil)
                #expect(store.state(for: moon.name, date: epoch) != nil)
            }
        }

        let restoredNames = [
            "Adrastea", "Cressida", "Desdemona", "Juliet", "Portia", "Puck", "Halimede",
        ]
        for name in restoredNames {
            #expect(StarfieldSceneFactory.satelliteMoons.contains { $0.name == name })
        }
    }

    @Test @MainActor func archiveIncludesEveryObjectInTheOtherStarSystems() {
        for system in StarfieldSceneFactory.cataloguedSystems {
            let archivedNames = InfoArchiveView.archivedObjectNames(
                for: system.starSystem
            )
            let simulatedNames = Set(
                system.stars.map(\.name) +
                system.planets.map(\.name) +
                system.belts.map(\.id)
            )

            #expect(simulatedNames.isSubset(of: archivedNames))
        }
    }

    @Test func canonicalXYOrbitRingMapsOntoTheOsculatingEllipse() {
        let transform = PredictedOrbit.ringTransform(
            semiMajorAxisAU: 2,
            eccentricity: 0.25,
            periapsisDirection: SIMD3(1, 0, 0),
            transverseDirection: SIMD3(0, 1, 0)
        )
        let semiMinor = Float(2 * sqrt(1 - 0.25 * 0.25))

        // canonicalOrbitRingPositions draws in X-Y. After the Horizons-to-
        // SceneKit axis conversion, canonical +Y must therefore map onto the
        // ellipse's transverse direction (SceneKit +Z in this example).
        let periapsisPoint = transform * SIMD4<Float>(1, 0, 0, 1)
        let transversePoint = transform * SIMD4<Float>(0, 1, 0, 1)
        #expect(simd_distance(
            SIMD3(periapsisPoint.x, periapsisPoint.y, periapsisPoint.z),
            SIMD3<Float>(1.5, 0, 0)
        ) < 1e-6)
        #expect(simd_distance(
            SIMD3(transversePoint.x, transversePoint.y, transversePoint.z),
            SIMD3<Float>(-0.5, 0, semiMinor)
        ) < 1e-6)
    }

    @Test @MainActor func everyOuterMoonPositionLiesOnItsRenderedOrbitGuide() throws {
        let formatter = ISO8601DateFormatter()
        let dates = try [
            "2000-01-02T00:00:00Z",
            "2025-01-02T00:00:00Z",
            "2100-01-02T00:00:00Z",
        ].map { try #require(formatter.date(from: $0)) }
        let outerParents = Set(["Jupiter", "Saturn", "Uranus", "Neptune"])
        let moons = StarfieldSceneFactory.satelliteMoons.filter {
            outerParents.contains($0.parentName)
        }
        let store = SolarSystemEphemerisStore.shared

        #expect(moons.count == 40)
        for moon in moons {
            for date in dates {
                let state = try #require(store.state(for: moon.name, date: date))
                let position = SolarSystemEphemerisStore.scenePosition(
                    fromHorizonsEclipticAU: state.positionAU
                )
                let transform = try #require(
                    store.orbitRingTransform(for: moon.name, date: date)
                )
                let canonicalPoint = simd_inverse(transform) * SIMD4<Float>(
                    Float(position.x),
                    Float(position.y),
                    Float(position.z),
                    1
                )
                let circleRadiusSquared =
                    canonicalPoint.x * canonicalPoint.x +
                    canonicalPoint.y * canonicalPoint.y

                #expect(abs(circleRadiusSquared - 1) < 0.002)
                #expect(abs(canonicalPoint.z) < 0.002)
            }
        }
    }

    @Test @MainActor func de442TrajectoryRingContainsTheExactDateSpecificPosition() throws {
        let formatter = ISO8601DateFormatter()
        let date = try #require(formatter.date(from: "2035-01-01T00:00:00Z"))
        let store = SolarSystemEphemerisStore.shared
        let period = try #require(
            StarfieldSceneFactory.Planet.modelPlanets.first { $0.name == "Saturn" }
        ).orbitDuration
        let positions = store.trajectoryRingPositions(
            for: "Saturn",
            date: date,
            orbitalPeriod: period,
            sampleCount: 512
        )
        let current = try #require(store.scenePosition(for: "Saturn", date: date))
        #expect(positions.count >= 514)
        let first = try #require(positions.first)
        let last = try #require(positions.last)
        #expect(abs(first.x - last.x) < 1e-15)
        #expect(abs(first.y - last.y) < 1e-15)
        #expect(abs(first.z - last.z) < 1e-15)
        #expect(positions.contains { position in
            simd_distance(
                SIMD3<Double>(Double(position.x), Double(position.y), Double(position.z)),
                SIMD3<Double>(Double(current.x), Double(current.y), Double(current.z))
            ) < 1e-10
        })

        let before = try #require(store.state(for: "Saturn", date: date.addingTimeInterval(-1)))
        let after = try #require(store.state(for: "Saturn", date: date.addingTimeInterval(1)))
        let state = try #require(store.state(for: "Saturn", date: date))
        let finiteDifferenceVelocity = (after.positionAU - before.positionAU) * (86_400 / 2)
        #expect(simd_distance(finiteDifferenceVelocity, state.velocityAUPerDay) < 1e-8)
    }

    @Test @MainActor func detailedAsteroidSectorsAttachInsideTheNestedBeltHierarchy() throws {
        let scene = StarfieldSceneFactory.makeScene(for: .solarSystem)
        let solarSystem = try #require(scene.rootNode.childNode(
            withName: "Centered Solar System Model",
            recursively: true
        ))
        let definition = try #require(StarfieldSceneFactory.beltDefinitions.first)
        let sector = StarfieldSceneFactory.makeDetailedAsteroidSector(
            for: definition,
            sectorIndex: 0,
            highDetail: true
        )

        #expect(StarfieldSceneFactory.attachDetailedAsteroidSector(
            sector,
            for: definition,
            to: solarSystem
        ))

        let rotationRoot = try #require(solarSystem.childNode(
            withName: "\(definition.id) Rotation Root",
            recursively: true
        ))
        #expect(sector.parent === rotationRoot)
        #expect(sector.childNodes.count == definition.detailedAsteroidsPerSector)
        for asteroid in sector.childNodes {
            #expect(asteroid.childNodes.count == 2)
        }
    }

    @Test @MainActor func markerColorsAlwaysFollowTheCurrentRenderFrameLock() throws {
        #if canImport(AppKit)
        let scene = StarfieldSceneFactory.makeScene(for: .solarSystem)
        let camera = StarfieldSceneFactory.makeCameraNode()
        scene.rootNode.addChildNode(camera)
        let view = InteractiveSCNView_macOS(frame: .zero, options: nil)
        view.scene = scene
        view.navigationCamera = camera

        func markerColor(for name: String) throws -> NSColor {
            let marker = try #require(scene.rootNode.childNode(
                withName: "\(name) Distance Marker",
                recursively: true
            ))
            let material = try #require(marker.childNodes.first?.geometry?.firstMaterial)
            return try #require(
                (material.emission.contents as? NSColor)?.usingColorSpace(.deviceRGB)
            )
        }

        var rendererTime: TimeInterval = 0
        view.renderer(view, updateAtTime: rendererTime)
        func renderNextFrame() {
            rendererTime += 1.0 / 60.0
            view.renderer(view, updateAtTime: rendererTime)
        }

        for name in ["Saturn", "Earth", "Moon", "Jupiter"] {
            view.setLockedObjectName(name)
            renderNextFrame()
            let lockedColor = try markerColor(for: name)
            #expect(lockedColor.redComponent > 0.9)
            #expect(lockedColor.greenComponent < 0.2)

            view.setLockedObjectName(nil)
            renderNextFrame()
            let unlockedColor = try markerColor(for: name)
            #expect(unlockedColor.redComponent > 0.99)
            #expect(unlockedColor.greenComponent > 0.99)
            #expect(unlockedColor.blueComponent > 0.99)
        }

        // Switching directly between targets must whiten the previous marker
        // in the same renderer-owned reconciliation pass.
        view.setLockedObjectName("Saturn")
        renderNextFrame()
        view.setLockedObjectName("Earth")
        renderNextFrame()
        let releasedSaturnColor = try markerColor(for: "Saturn")
        let lockedEarthColor = try markerColor(for: "Earth")
        #expect(releasedSaturnColor.greenComponent > 0.99)
        #expect(lockedEarthColor.greenComponent < 0.2)

        // A target can disappear between SwiftUI selection and SceneKit's
        // presentation lookup. That failed acquisition must still release the
        // previous target instead of allowing it to become red again.
        let mars = try #require(scene.rootNode.childNode(
            withName: "Mars",
            recursively: true
        ))
        mars.removeFromParentNode()
        view.setLockedObjectName("Mars")
        renderNextFrame()
        let releasedEarthColor = try markerColor(for: "Earth")
        #expect(releasedEarthColor.redComponent > 0.99)
        #expect(releasedEarthColor.greenComponent > 0.99)
        #expect(releasedEarthColor.blueComponent > 0.99)
        #endif
    }

    @Test @MainActor func initialCameraAnglesAimAtEarth() throws {
        let scene = StarfieldSceneFactory.makeScene(for: .solarSystem)
        let earth = try #require(scene.rootNode.childNode(
            withName: "Earth",
            recursively: true
        ))
        earth.position = SCNVector3(0.72, -0.04, -0.69)
        let cameraPosition = StarfieldSceneFactory.cameraSpawnPosition
        let angles = try #require(StarfieldSceneFactory.earthFacingCameraAngles(
            in: scene,
            from: cameraPosition
        ))

        let expected = simd_normalize(SIMD3<Double>(
            Double(earth.worldPosition.x - cameraPosition.x),
            Double(earth.worldPosition.y - cameraPosition.y),
            Double(earth.worldPosition.z - cameraPosition.z)
        ))
        let reconstructedForward = SIMD3<Double>(
            -sin(Double(angles.y)) * cos(Double(angles.x)),
            sin(Double(angles.x)),
            -cos(Double(angles.y)) * cos(Double(angles.x))
        )
        #expect(simd_dot(expected, reconstructedForward) > 0.999_999)
    }

    @Test @MainActor func cataloguedSystemsContainTheirConfirmedArchitecture() throws {
        let expectedObjects: [StarSystem: Set<String>] = [
            .alphaCentauri: ["Alpha Centauri A", "Alpha Centauri B", "Proxima Centauri", "Proxima Centauri d", "Proxima Centauri b"],
            .barnardsStar: ["Barnard's Star", "Barnard d", "Barnard b", "Barnard c", "Barnard e"],
            .sirius: ["Sirius A", "Sirius B"],
            .epsilonEridani: ["Epsilon Eridani", "Epsilon Eridani b"],
        ]

        for (starSystem, expectedNames) in expectedObjects {
            let scene = StarfieldSceneFactory.makeScene(for: starSystem)
            let definition = try #require(StarfieldSceneFactory.cataloguedSystem(for: starSystem))
            #expect(scene.rootNode.childNode(withName: definition.rootName, recursively: true) != nil)
            #expect(Set(StarfieldSceneFactory.objectNames(for: starSystem)) == expectedNames)
            #expect(Set(StarfieldSceneFactory.navigationObjects(in: scene).map(\.nodeName)) == expectedNames)

            for star in definition.stars {
                #expect(scene.rootNode.childNode(withName: star.name, recursively: true) != nil)
                if star.orbit != nil {
                    #expect(scene.rootNode.childNode(withName: "\(star.name) Orbit Ring", recursively: true) != nil)
                }
            }
            for planet in definition.planets {
                #expect(scene.rootNode.childNode(withName: planet.name, recursively: true) != nil)
                #expect(scene.rootNode.childNode(withName: "\(planet.name) Orbit Ring", recursively: true) != nil)
                #expect(scene.rootNode.childNode(withName: "\(planet.name) Distance Marker", recursively: true) != nil)
            }
        }

        let alphaNames = expectedObjects[.alphaCentauri]!
        #expect(!alphaNames.contains("Proxima Centauri c"))
        #expect(!alphaNames.contains("Alpha Centauri A b"))
    }

    @Test @MainActor func cataloguedSystemsUseAuditedOrbitalSolutions() throws {
        let alpha = try #require(StarfieldSceneFactory.cataloguedSystem(for: .alphaCentauri))
        let alphaA = try #require(alpha.stars.first { $0.name == "Alpha Centauri A" })
        let proxima = try #require(alpha.stars.first { $0.name == "Proxima Centauri" })
        #expect(abs(alphaA.radius / StarfieldSceneFactory.solarRadiusAU - 1.2175) < 0.000_01)
        #expect(abs(try #require(alphaA.orbit).eccentricity - 0.51947) < 0.000_001)
        #expect(abs(try #require(proxima.orbit).semiMajorAxis - 8_200) < 0.001)
        #expect(abs(try #require(proxima.orbit).eccentricity - 0.497) < 0.000_001)

        let sirius = try #require(StarfieldSceneFactory.cataloguedSystem(for: .sirius))
        let siriusB = try #require(sirius.stars.first { $0.name == "Sirius B" })
        #expect(abs(siriusB.radius / StarfieldSceneFactory.solarRadiusAU - 0.008098) < 0.000_000_1)
        #expect(abs(siriusB.luminosityScale - 0.02448) < 0.000_001)
        #expect(abs(try #require(siriusB.orbit).eccentricity - 0.59142) < 0.000_001)

        let epsilon = try #require(StarfieldSceneFactory.cataloguedSystem(for: .epsilonEridani))
        let epsilonStar = try #require(epsilon.stars.first)
        let epsilonB = try #require(epsilon.planets.first)
        #expect(abs(epsilonStar.radius / StarfieldSceneFactory.solarRadiusAU - 0.735) < 0.000_01)
        #expect(abs(epsilonB.orbit.eccentricity - 0.06) < 0.000_001)
        #expect(abs(epsilonB.orbit.inclination - .pi * 40 / 180) < 0.000_001)
        #expect(abs(epsilonB.orbit.longitudeOfAscendingNode - .pi * 186 / 180) < 0.000_001)
    }

    @Test @MainActor func cataloguedPlanetsFollowTheirOneRenderedOrbitRing() throws {
        let startDate = Date(timeIntervalSince1970: 1_800_000_000)
        for starSystem in [StarSystem.alphaCentauri, .barnardsStar, .epsilonEridani] {
            let scene = StarfieldSceneFactory.makeScene(for: starSystem)
            let definition = try #require(StarfieldSceneFactory.cataloguedSystem(for: starSystem))
            StarfieldSceneFactory.applySimulationTime(
                0,
                simulationDate: startDate,
                simulationMode: .regular,
                to: scene
            )
            for planet in definition.planets {
                let node = try #require(scene.rootNode.childNode(withName: planet.name, recursively: true))
                let expected = planet.orbit.position(at: startDate)
                #expect(simd_distance(
                    SIMD3(Float(node.position.x), Float(node.position.y), Float(node.position.z)),
                    SIMD3(Float(expected.x), Float(expected.y), Float(expected.z))
                ) < 0.000_001)
                let ringCount = node.parent?.childNodes.filter {
                    $0.name == "\(planet.name) Orbit Ring"
                }.count
                #expect(ringCount == 1)
            }
        }
    }

    @Test @MainActor func moonTrailToggleBuildsAnAbsoluteGlowingHistory() throws {
        let scene = StarfieldSceneFactory.makeScene(for: .solarSystem)
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        StarfieldSceneFactory.applySimulationTime(
            0,
            simulationDate: date,
            simulationMode: .regular,
            to: scene
        )
        SCNTransaction.flush()

        let controller = StarfieldSceneFactory.MoonTrailController { moon, sampleDate in
            let moonAngle = CGFloat(
                sampleDate.timeIntervalSince1970 /
                    max(abs(moon.orbitDuration), 1)
            ) * .pi * 2
            let planetAngle = CGFloat(
                sampleDate.timeIntervalSince1970 / (365.25 * 86_400)
            ) * .pi * 2
            return SCNVector3(
                cos(planetAngle) + cos(moonAngle) * moon.orbitRadius,
                0,
                sin(planetAngle) + sin(moonAngle) * moon.orbitRadius
            )
        }
        controller.setEnabled(true, in: scene)
        controller.update(
            in: scene,
            at: date
        )
        let moon = try #require(StarfieldSceneFactory.satelliteMoons.first {
            $0.name == "Moon"
        })
        controller.update(
            in: scene,
            at: date.addingTimeInterval(moon.orbitDuration / 10)
        )

        let trailName = StarfieldSceneFactory.MoonTrailController.nodeName(for: "Moon")
        let trail = try #require(scene.rootNode.childNode(
            withName: trailName,
            recursively: true
        ))
        let solarSystem = try #require(scene.rootNode.childNode(
            withName: "Centered Solar System Model",
            recursively: true
        ))
        #expect(trail.parent === solarSystem)
        #expect(try #require(trail.geometry?.sources(for: .vertex).first).vectorCount >= 2)
        #expect(trail.geometry?.firstMaterial?.lightingModel == .constant)
        #expect(trail.opacity > 0)

        let earthMarker = try #require(scene.rootNode.childNode(
            withName: "Earth Distance Marker",
            recursively: true
        ))
        earthMarker.opacity = 0.35
        controller.update(
            in: scene,
            at: date.addingTimeInterval(moon.orbitDuration / 10)
        )
        #expect(abs(trail.opacity - 0.35) < 0.000_1)

        controller.setEnabled(false, in: scene)
        // SwiftUI only posts the request; the renderer owns the actual node
        // retirement at its next frame boundary.
        controller.update(
            in: scene,
            at: date.addingTimeInterval(moon.orbitDuration / 5)
        )
        #expect(scene.rootNode.childNode(withName: trailName, recursively: true) == nil)

        // Disabling is idempotent and later render updates must neither
        // recreate the trail nor touch cleared history.
        controller.update(
            in: scene,
            at: date.addingTimeInterval(moon.orbitDuration / 5)
        )
        controller.setEnabled(false, in: scene)
        #expect(scene.rootNode.childNode(withName: trailName, recursively: true) == nil)

        controller.setEnabled(true, in: scene)
        controller.update(
            in: scene,
            at: date.addingTimeInterval(moon.orbitDuration / 5)
        )
        #expect(scene.rootNode.childNode(withName: trailName, recursively: true) != nil)
        controller.setEnabled(false, in: scene)
        controller.update(
            in: scene,
            at: date.addingTimeInterval(moon.orbitDuration / 4)
        )
        #expect(scene.rootNode.childNode(withName: trailName, recursively: true) == nil)
    }

    @Test @MainActor func epsilonEridaniDebrisBeltsAndCatalogCameraAreAvailable() throws {
        let scene = StarfieldSceneFactory.makeScene(for: .epsilonEridani)
        let definition = try #require(StarfieldSceneFactory.cataloguedSystem(for: .epsilonEridani))
        #expect(definition.belts.count == 3)
        for belt in definition.belts {
            #expect(scene.rootNode.childNode(withName: "\(belt.id) Rotation Root", recursively: true) != nil)
        }

        let angles = try #require(StarfieldSceneFactory.spawnFacingCameraAngles(
            in: scene,
            starSystem: .epsilonEridani,
            from: StarfieldSceneFactory.cameraSpawnPosition
        ))
        #expect(angles.x.isFinite)
        #expect(angles.y.isFinite)
        #expect(StarfieldSceneFactory.maximumCataloguedSystemRenderDistance >= 30_000)
    }

    @Test @MainActor func proximaNeighborhoodUsesAStableFloatingOrigin() throws {
        let scene = StarfieldSceneFactory.makeScene(for: .alphaCentauri)
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        StarfieldSceneFactory.applySimulationTime(
            0,
            simulationDate: date,
            simulationMode: .regular,
            to: scene
        )
        let proxima = try #require(scene.rootNode.childNode(
            withName: "Proxima Centauri",
            recursively: true
        ))
        let proximaAnchor = try #require(proxima.parent)
        let originalPosition = proximaAnchor.position
        #expect(simd_length(SIMD3<Double>(
            Double(originalPosition.x),
            Double(originalPosition.y),
            Double(originalPosition.z)
        )) > 4_000)

        StarfieldSceneFactory.rebaseCataloguedSystem(
            .alphaCentauri,
            in: scene,
            by: originalPosition
        )
        StarfieldSceneFactory.applySimulationTime(
            0,
            simulationDate: date,
            simulationMode: .regular,
            to: scene
        )

        let rebasedDistance = simd_length(SIMD3<Double>(
            Double(proximaAnchor.position.x),
            Double(proximaAnchor.position.y),
            Double(proximaAnchor.position.z)
        ))
        #expect(rebasedDistance < 0.002)
        let planet = try #require(scene.rootNode.childNode(
            withName: "Proxima Centauri b",
            recursively: true
        ))
        let definition = try #require(
            StarfieldSceneFactory.cataloguedSystem(for: .alphaCentauri)?
                .planets.first(where: { $0.name == "Proxima Centauri b" })
        )
        let expectedLocalPosition = definition.orbit.position(at: date)
        #expect(simd_distance(
            SIMD3<Double>(Double(planet.position.x), Double(planet.position.y), Double(planet.position.z)),
            SIMD3<Double>(Double(expectedLocalPosition.x), Double(expectedLocalPosition.y), Double(expectedLocalPosition.z))
        ) < 0.000_000_1)
        #expect(StarfieldSceneFactory.maximumNavigationDistance(for: .alphaCentauri) == 30_000)
        #expect(StarfieldSceneFactory.maximumNavigationDistance(for: .epsilonEridani) == 500)
    }

    @Test @MainActor func stellarSpinDoesNotRotateEpsilonEridaniPlanetaryFrame() throws {
        let scene = StarfieldSceneFactory.makeScene(for: .epsilonEridani)
        let star = try #require(scene.rootNode.childNode(
            withName: "Epsilon Eridani",
            recursively: true
        ))
        let planet = try #require(scene.rootNode.childNode(
            withName: "Epsilon Eridani b",
            recursively: true
        ))
        let ring = try #require(scene.rootNode.childNode(
            withName: "Epsilon Eridani b Orbit Ring",
            recursively: true
        ))
        #expect(planet.parent === ring.parent)
        #expect(star.parent === ring.parent)

        let date = Date(timeIntervalSince1970: 1_800_000_000)
        StarfieldSceneFactory.applySimulationTime(
            5 * 86_400,
            simulationDate: date,
            simulationMode: .regular,
            to: scene
        )
        #expect(abs(star.eulerAngles.y) > 0.01)
        #expect(abs(ring.eulerAngles.x) < 0.000_001)
        #expect(abs(ring.eulerAngles.y) < 0.000_001)
        #expect(abs(ring.eulerAngles.z) < 0.000_001)
        #expect(abs(ring.parent?.eulerAngles.y ?? 1) < 0.000_001)
        let definition = try #require(
            StarfieldSceneFactory.cataloguedSystem(for: .epsilonEridani)?
                .planets.first
        )
        let expected = definition.orbit.position(at: date)
        #expect(simd_distance(
            SIMD3<Double>(Double(planet.position.x), Double(planet.position.y), Double(planet.position.z)),
            SIMD3<Double>(Double(expected.x), Double(expected.y), Double(expected.z))
        ) < 0.000_000_1)
    }

    @Test @MainActor func epsilonEridaniUsesMeasuredPlanetAndDebrisPlanes() throws {
        let system = try #require(
            StarfieldSceneFactory.cataloguedSystem(for: .epsilonEridani)
        )
        let planet = try #require(system.planets.first)
        #expect(abs(planet.orbit.eccentricity - 0.06) < 0.000_001)
        #expect(abs(planet.orbit.periodDays - 2_680) < 0.000_001)
        #expect(abs(planet.orbit.inclination - 40 * .pi / 180) < 0.000_001)
        #expect(abs(planet.orbit.longitudeOfAscendingNode - 186 * .pi / 180) < 0.000_001)

        #expect(system.belts.count == 3)
        for belt in system.belts {
            #expect(abs(belt.inclination - 33.7 * .pi / 180) < 0.000_001)
            #expect(abs(belt.longitudeOfAscendingNode - -1.1 * .pi / 180) < 0.000_001)
        }
        let outer = try #require(system.belts.last)
        #expect(abs(outer.innerRadius - 64.35) < 0.000_001)
        #expect(abs(outer.outerRadius - 74.85) < 0.000_001)

        let scene = StarfieldSceneFactory.makeScene(for: .epsilonEridani)
        let plane = try #require(scene.rootNode.childNode(
            withName: "Epsilon Eridani Outer Comet Ring Orbital Plane",
            recursively: true
        ))
        let spinner = try #require(scene.rootNode.childNode(
            withName: "Epsilon Eridani Outer Comet Ring Rotation Root",
            recursively: true
        ))
        #expect(spinner.parent === plane)
        #expect(abs(plane.simdTransform.columns.1.y - cos(Float(33.7 * .pi / 180))) < 0.000_001)

        let rebase = SCNVector3(40, -3, 12)
        StarfieldSceneFactory.rebaseCataloguedSystem(
            .epsilonEridani,
            in: scene,
            by: rebase
        )
        StarfieldSceneFactory.applySimulationTime(
            86_400,
            simulationDate: Date(timeIntervalSince1970: 1_800_000_000),
            simulationMode: .regular,
            to: scene
        )
        #expect(simd_distance(
            plane.simdPosition,
            SIMD3<Float>(Float(-rebase.x), Float(-rebase.y), Float(-rebase.z))
        ) < 0.000_001)
        #expect(simd_length(spinner.simdPosition) < 0.000_001)
    }

    @Test @MainActor func cataloguedBeltsUseLogicalZoomDistanceAfterRebasing() throws {
        let directScene = StarfieldSceneFactory.makeScene(for: .epsilonEridani)
        let rebasedScene = StarfieldSceneFactory.makeScene(for: .epsilonEridani)
        let cameraPosition = SCNVector3(180, 0, 0)
        StarfieldSceneFactory.updateCataloguedBeltAppearance(
            for: .epsilonEridani,
            cameraPosition: cameraPosition,
            in: directScene
        )
        StarfieldSceneFactory.rebaseCataloguedSystem(
            .epsilonEridani,
            in: rebasedScene,
            by: cameraPosition
        )
        StarfieldSceneFactory.updateCataloguedBeltAppearance(
            for: .epsilonEridani,
            cameraPosition: SCNVector3Zero,
            in: rebasedScene
        )

        let beltName = "Epsilon Eridani Outer Comet Ring Distant Point Cloud"
        let directBelt = try #require(directScene.rootNode.childNode(
            withName: beltName,
            recursively: true
        ))
        let rebasedBelt = try #require(rebasedScene.rootNode.childNode(
            withName: beltName,
            recursively: true
        ))
        #expect(directBelt.geometry?.elements.first?.primitiveRange.length ==
            rebasedBelt.geometry?.elements.first?.primitiveRange.length)
        #expect(abs(directBelt.opacity - rebasedBelt.opacity) < 0.000_001)
    }

    @Test @MainActor func cataloguedBeltsStreamDetailedMarkedObjectsInTheirOwnPlanes() throws {
        let scene = StarfieldSceneFactory.makeScene(for: .epsilonEridani)
        let system = try #require(StarfieldSceneFactory.cataloguedSystem(for: .epsilonEridani))
        let systemRoot = try #require(scene.rootNode.childNode(
            withName: system.rootName,
            recursively: true
        ))
        #expect(StarfieldSceneFactory.streamingBeltDefinitions(for: .epsilonEridani).count == 3)

        for (sectorIndex, belt) in system.belts.enumerated() {
            #expect(belt.detailedAsteroidsPerSector > 0)
            #expect(belt.detailLoadDistance > 0)
            #expect(belt.minimumRenderedRadius > 0)

            let plane = try #require(systemRoot.childNode(
                withName: "\(belt.id) Orbital Plane",
                recursively: true
            ))
            let radius = (belt.innerRadius + belt.outerRadius) / 2
            let systemPosition = plane.convertPosition(
                SCNVector3(radius, 0, 0),
                to: systemRoot
            )
            let recoveredBeltPosition = StarfieldSceneFactory.beltLocalPosition(
                for: systemPosition,
                definition: belt
            )
            #expect(abs(recoveredBeltPosition.x - radius) < 0.000_1)
            #expect(abs(recoveredBeltPosition.y) < 0.000_1)
            #expect(abs(recoveredBeltPosition.z) < 0.000_1)

            let sector = StarfieldSceneFactory.makeDetailedAsteroidSector(
                for: belt,
                sectorIndex: sectorIndex,
                highDetail: true
            )
            #expect(StarfieldSceneFactory.attachDetailedAsteroidSector(
                sector,
                for: belt,
                to: systemRoot
            ))
            #expect(sector.childNodes.count == belt.detailedAsteroidsPerSector)
            for asteroid in sector.childNodes {
                #expect(asteroid.childNodes.count == 2)
            }
        }

        StarfieldSceneFactory.updateCataloguedBeltAppearance(
            for: .epsilonEridani,
            cameraPosition: SCNVector3Zero,
            in: scene,
            hiddenBeltIDs: Set(system.belts.map(\.id))
        )
        for belt in system.belts {
            let distantLayer = try #require(scene.rootNode.childNode(
                withName: "\(belt.id) Distant Point Cloud",
                recursively: true
            ))
            #expect(distantLayer.opacity == 0)
        }
    }

}
