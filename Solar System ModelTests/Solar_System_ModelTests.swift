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
        #expect(store.bodies.count == 10)

        let formatter = ISO8601DateFormatter()
        let jupiterEncounter = try #require(
            formatter.date(from: "1979-03-05T12:05:00Z")
        )
        let voyager = try #require(
            store.scenePosition(for: "Voyager 1", date: jupiterEncounter)
        )
        let jupiter = try #require(
            store.scenePosition(for: "Jupiter", date: jupiterEncounter)
        )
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
            #expect(mission.store.bodies.count == 10)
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

    @Test @MainActor func replayMoonTrackUsesTheHistoricalSPICEState() throws {
        for store in [
            MissionReplayStores.voyager1,
            MissionReplayStores.voyager2,
            MissionReplayStores.marsCuriosity,
            MissionReplayStores.cassiniHuygens,
        ] {
            let date = store.missionStartDate
            let moonPosition = try #require(store.scenePosition(
                for: "Moon",
                date: date,
                relativeTo: "Earth"
            ))
            let ring = store.orbitRingPositions(
                for: "Moon",
                relativeTo: "Earth",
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

    @Test @MainActor func unlockingSaturnRestoresItsWhiteNameTag() throws {
        #if canImport(AppKit)
        let scene = StarfieldSceneFactory.makeScene(for: .solarSystem)
        let camera = StarfieldSceneFactory.makeCameraNode()
        scene.rootNode.addChildNode(camera)
        let view = InteractiveSCNView_macOS(frame: .zero, options: nil)
        view.scene = scene
        view.navigationCamera = camera

        let marker = try #require(scene.rootNode.childNode(
            withName: "Saturn Distance Marker",
            recursively: true
        ))
        let material = try #require(marker.childNodes.first?.geometry?.firstMaterial)

        view.setLockedObjectName("Saturn")
        let lockedColor = try #require(
            (material.emission.contents as? NSColor)?.usingColorSpace(.deviceRGB)
        )
        #expect(lockedColor.redComponent > 0.9)
        #expect(lockedColor.greenComponent < 0.2)

        view.setLockedObjectName(nil)
        let unlockedColor = try #require(
            (material.emission.contents as? NSColor)?.usingColorSpace(.deviceRGB)
        )
        #expect(unlockedColor.redComponent > 0.99)
        #expect(unlockedColor.greenComponent > 0.99)
        #expect(unlockedColor.blueComponent > 0.99)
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

}
