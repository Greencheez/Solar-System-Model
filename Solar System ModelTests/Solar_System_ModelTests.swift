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

}
