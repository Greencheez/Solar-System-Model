import Foundation
import SceneKit
import simd

/// Shared runtime reader for compact replay assets produced from NAIF SPICE
/// SPKs. States are geometric, heliocentric ECLIPJ2000 vectors in AU and
/// AU/day, so every mission uses the same interpolation and scene conversion.
final class MissionReplayEphemerisStore {

    struct Sample: Sendable {
        let unixSecondsUTC: Double
        let positionAU: SIMD3<Double>
        let velocityAUPerDay: SIMD3<Double>
    }

    struct Body: Sendable {
        let naifID: Int32
        let samples: [Sample]

        func state(at date: Date) -> EphemerisState? {
            guard samples.count >= 2 else { return nil }
            let epoch = date.timeIntervalSince1970
            if epoch <= samples[0].unixSecondsUTC {
                return EphemerisState(
                    positionAU: samples[0].positionAU,
                    velocityAUPerDay: samples[0].velocityAUPerDay
                )
            }
            if epoch >= samples[samples.count - 1].unixSecondsUTC {
                let last = samples[samples.count - 1]
                return EphemerisState(
                    positionAU: last.positionAU,
                    velocityAUPerDay: last.velocityAUPerDay
                )
            }

            let upper = upperBound(for: epoch)
            let first = samples[upper - 1]
            let second = samples[upper]
            let spanSeconds = second.unixSecondsUTC - first.unixSecondsUTC
            guard spanSeconds > 0 else {
                return EphemerisState(
                    positionAU: first.positionAU,
                    velocityAUPerDay: first.velocityAUPerDay
                )
            }

            let t = (epoch - first.unixSecondsUTC) / spanSeconds
            let durationDays = spanSeconds / 86_400.0
            let t2 = t * t
            let t3 = t2 * t
            let h00 = 2 * t3 - 3 * t2 + 1
            let h10 = t3 - 2 * t2 + t
            let h01 = -2 * t3 + 3 * t2
            let h11 = t3 - t2
            let position =
                h00 * first.positionAU +
                h10 * durationDays * first.velocityAUPerDay +
                h01 * second.positionAU +
                h11 * durationDays * second.velocityAUPerDay
            let dh00 = 6 * t2 - 6 * t
            let dh10 = 3 * t2 - 4 * t + 1
            let dh01 = -6 * t2 + 6 * t
            let dh11 = 3 * t2 - 2 * t
            let velocity =
                (dh00 * first.positionAU + dh01 * second.positionAU) / durationDays +
                dh10 * first.velocityAUPerDay +
                dh11 * second.velocityAUPerDay
            return EphemerisState(positionAU: position, velocityAUPerDay: velocity)
        }

        /// Tessellates the same Hermite curve used by runtime placement. Long,
        /// nearly straight cruise spans remain compact, while curved spans are
        /// subdivided until both time spacing and geometric deviation are
        /// small enough for a stable SceneKit polyline.
        func renderSamples() -> [Sample] {
            guard samples.count >= 2 else { return samples }
            var result: [Sample] = [samples[0]]
            result.reserveCapacity(samples.count * 2)
            for index in 0..<(samples.count - 1) {
                appendRenderSegment(
                    first: samples[index],
                    second: samples[index + 1],
                    t0: 0,
                    t1: 1,
                    position0: samples[index].positionAU,
                    position1: samples[index + 1].positionAU,
                    depth: 0,
                    to: &result
                )
            }
            return result
        }

        private func appendRenderSegment(
            first: Sample,
            second: Sample,
            t0: Double,
            t1: Double,
            position0: SIMD3<Double>,
            position1: SIMD3<Double>,
            depth: Int,
            to result: inout [Sample]
        ) {
            let midpointT = (t0 + t1) / 2
            let midpoint = interpolatedSample(first: first, second: second, t: midpointT)
            let linearMidpoint = (position0 + position1) / 2
            let chordLength = simd_distance(position0, position1)
            let curveDeviation = simd_distance(midpoint.positionAU, linearMidpoint)
            let spanSeconds = (second.unixSecondsUTC - first.unixSecondsUTC) * (t1 - t0)
            let tolerance = max(chordLength * 0.000_1, 1e-10)
            let needsSubdivision = spanSeconds > 21_600 || curveDeviation > tolerance

            if needsSubdivision, depth < 10 {
                appendRenderSegment(
                    first: first,
                    second: second,
                    t0: t0,
                    t1: midpointT,
                    position0: position0,
                    position1: midpoint.positionAU,
                    depth: depth + 1,
                    to: &result
                )
                appendRenderSegment(
                    first: first,
                    second: second,
                    t0: midpointT,
                    t1: t1,
                    position0: midpoint.positionAU,
                    position1: position1,
                    depth: depth + 1,
                    to: &result
                )
            } else {
                result.append(interpolatedSample(first: first, second: second, t: t1))
            }
        }

        private func interpolatedSample(first: Sample, second: Sample, t: Double) -> Sample {
            let durationDays = (second.unixSecondsUTC - first.unixSecondsUTC) / 86_400
            let t2 = t * t
            let t3 = t2 * t
            let h00 = 2 * t3 - 3 * t2 + 1
            let h10 = t3 - 2 * t2 + t
            let h01 = -2 * t3 + 3 * t2
            let h11 = t3 - t2
            let position =
                h00 * first.positionAU +
                h10 * durationDays * first.velocityAUPerDay +
                h01 * second.positionAU +
                h11 * durationDays * second.velocityAUPerDay
            let dh00 = 6 * t2 - 6 * t
            let dh10 = 3 * t2 - 4 * t + 1
            let dh01 = -6 * t2 + 6 * t
            let dh11 = 3 * t2 - 2 * t
            let velocity =
                (dh00 * first.positionAU + dh01 * second.positionAU) / durationDays +
                dh10 * first.velocityAUPerDay +
                dh11 * second.velocityAUPerDay
            return Sample(
                unixSecondsUTC: first.unixSecondsUTC +
                    (second.unixSecondsUTC - first.unixSecondsUTC) * t,
                positionAU: position,
                velocityAUPerDay: velocity
            )
        }

        func completedSegmentCount(at date: Date) -> Int {
            guard samples.count >= 2 else { return 0 }
            let epoch = date.timeIntervalSince1970
            if epoch <= samples[0].unixSecondsUTC { return 0 }
            if epoch >= samples[samples.count - 1].unixSecondsUTC {
                return samples.count - 1
            }
            return max(upperBound(for: epoch) - 1, 0)
        }

        func lastCompletedPosition(at date: Date) -> SIMD3<Double>? {
            guard !samples.isEmpty else { return nil }
            let epoch = date.timeIntervalSince1970
            if epoch <= samples[0].unixSecondsUTC { return samples[0].positionAU }
            if epoch >= samples[samples.count - 1].unixSecondsUTC {
                return samples[samples.count - 1].positionAU
            }
            return samples[max(upperBound(for: epoch) - 1, 0)].positionAU
        }

        private func upperBound(for epoch: Double) -> Int {
            var low = 0
            var high = samples.count
            while low < high {
                let middle = (low + high) / 2
                if samples[middle].unixSecondsUTC <= epoch {
                    low = middle + 1
                } else {
                    high = middle
                }
            }
            return min(max(low, 1), samples.count - 1)
        }
    }

    private(set) var bodies: [String: Body] = [:]
    private(set) var loadingError: Error?
    let spacecraftName: String
    private let fallbackMissionStartDate: Date
    private lazy var renderedSpacecraftSamples: [Sample] = {
        bodies[spacecraftName]?.renderSamples() ?? []
    }()

    var missionStartDate: Date {
        bodies[spacecraftName]?.samples.first.map {
            Date(timeIntervalSince1970: $0.unixSecondsUTC)
        } ?? fallbackMissionStartDate
    }

    var missionStopDate: Date {
        bodies[spacecraftName]?.samples.last.map {
            Date(timeIntervalSince1970: $0.unixSecondsUTC)
        } ?? fallbackMissionStartDate
    }

    var isAvailable: Bool {
        loadingError == nil && bodies[spacecraftName] != nil
    }

    init(
        resourceName: String,
        magic: String,
        spacecraftName: String,
        fallbackMissionStartDate: Date
    ) {
        self.spacecraftName = spacecraftName
        self.fallbackMissionStartDate = fallbackMissionStartDate
        do {
            bodies = try Self.loadPack(resourceName: resourceName, magic: magic)
        } catch {
            loadingError = error
        }
    }

    func scenePosition(for bodyName: String, date: Date) -> SCNVector3? {
        guard let state = bodies[bodyName]?.state(at: date) else { return nil }
        return Self.scenePosition(fromEclipticAU: state.positionAU)
    }

    func sceneSpeedAUPerSecond(for bodyName: String, date: Date) -> CGFloat? {
        guard let state = bodies[bodyName]?.state(at: date) else { return nil }
        return CGFloat(simd_length(state.velocityAUPerDay) / 86_400.0)
    }

    func scenePosition(
        for bodyName: String,
        date: Date,
        relativeTo centerBodyName: String
    ) -> SCNVector3? {
        guard
            let body = scenePosition(for: bodyName, date: date),
            let center = scenePosition(for: centerBodyName, date: date)
        else { return nil }
        return SCNVector3(
            body.x - center.x,
            body.y - center.y,
            body.z - center.z
        )
    }

    func orbitRingPositions(
        for bodyName: String,
        relativeTo centerBodyName: String,
        date: Date,
        sampleCount: Int
    ) -> [SCNVector3] {
        guard
            let bodyState = bodies[bodyName]?.state(at: date),
            let centerState = bodies[centerBodyName]?.state(at: date),
            let gravitationalParameter = Self.gravitationalParameterAU3PerDay2(
                for: centerBodyName
            )
        else { return [] }

        let relativeState = EphemerisSample(
            julianDayTDB: date.timeIntervalSince1970 / 86_400.0 + 2_440_587.5,
            calendarDateTDB: "",
            positionAU: bodyState.positionAU - centerState.positionAU,
            velocityAUPerDay: bodyState.velocityAUPerDay - centerState.velocityAUPerDay
        )
        guard let orbit = PredictedOrbit(
            sample: relativeState,
            gravitationalParameterAU3PerDay2: gravitationalParameter
        ) else { return [] }

        return orbit.ringPositions(sampleCount: sampleCount).map { position in
            SCNVector3(
                CGFloat(position.x),
                CGFloat(position.z),
                CGFloat(position.y)
            )
        }
    }

    func trajectoryPositions() -> [SCNVector3] {
        renderedSpacecraftSamples.map {
            Self.scenePosition(fromEclipticAU: $0.positionAU)
        }
    }

    func completedSegmentCount(at date: Date) -> Int {
        completedRenderedSegmentCount(at: date)
    }

    func trailTipStartPosition(at date: Date) -> SCNVector3? {
        guard let sample = lastCompletedRenderedSample(at: date) else { return nil }
        return Self.scenePosition(fromEclipticAU: sample.positionAU)
    }

    /// Returns the active trail segment in spacecraft-local coordinates. Its
    /// final vertex is exactly zero, so attaching the node to the spacecraft
    /// guarantees a visually connected tip even at Voyager-scale distances.
    func trailTipPositionsRelativeToSpacecraft(at date: Date) -> [SCNVector3] {
        guard
            let current = bodies[spacecraftName]?.state(at: date),
            let previous = lastCompletedRenderedSample(at: date)
        else { return [] }
        let delta = previous.positionAU - current.positionAU
        return [
            Self.scenePosition(fromEclipticAU: delta),
            SCNVector3Zero,
        ]
    }

    private func completedRenderedSegmentCount(at date: Date) -> Int {
        guard renderedSpacecraftSamples.count >= 2 else { return 0 }
        let epoch = date.timeIntervalSince1970
        if epoch <= renderedSpacecraftSamples[0].unixSecondsUTC { return 0 }
        if epoch >= renderedSpacecraftSamples[renderedSpacecraftSamples.count - 1].unixSecondsUTC {
            return renderedSpacecraftSamples.count - 1
        }
        return max(renderedSampleUpperBound(for: epoch) - 1, 0)
    }

    private func lastCompletedRenderedSample(at date: Date) -> Sample? {
        guard !renderedSpacecraftSamples.isEmpty else { return nil }
        let epoch = date.timeIntervalSince1970
        if epoch <= renderedSpacecraftSamples[0].unixSecondsUTC {
            return renderedSpacecraftSamples[0]
        }
        if epoch >= renderedSpacecraftSamples[renderedSpacecraftSamples.count - 1].unixSecondsUTC {
            return renderedSpacecraftSamples[renderedSpacecraftSamples.count - 1]
        }
        return renderedSpacecraftSamples[renderedSampleUpperBound(for: epoch) - 1]
    }

    private func renderedSampleUpperBound(for epoch: Double) -> Int {
        var low = 0
        var high = renderedSpacecraftSamples.count
        while low < high {
            let middle = (low + high) / 2
            if renderedSpacecraftSamples[middle].unixSecondsUTC <= epoch {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return min(max(low, 1), renderedSpacecraftSamples.count - 1)
    }

    private static func scenePosition(fromEclipticAU position: SIMD3<Double>) -> SCNVector3 {
        SCNVector3(CGFloat(position.x), CGFloat(position.z), CGFloat(position.y))
    }

    private static func gravitationalParameterAU3PerDay2(
        for centerBodyName: String
    ) -> Double? {
        // Replay packs currently need an osculating Earth-relative guide for
        // the Moon. Keep the conversion beside the SPICE state conversion so
        // future replay bodies can add their central-body GM in one place.
        let gmKilometers3PerSecond2: Double
        switch centerBodyName {
        case "Earth": gmKilometers3PerSecond2 = 398_600.435507
        default: return nil
        }
        let kilometersPerAU = 149_597_870.7
        return gmKilometers3PerSecond2 * 86_400 * 86_400 /
            (kilometersPerAU * kilometersPerAU * kilometersPerAU)
    }

    private static func loadPack(
        resourceName: String,
        magic: String
    ) throws -> [String: Body] {
        guard let url = Bundle.main.url(forResource: resourceName, withExtension: "bin") else {
            throw CocoaError(.fileNoSuchFile)
        }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        var reader = BinaryReader(data: data)
        guard try reader.readBytes(count: 8) == Data(magic.utf8) else {
            throw CocoaError(.fileReadCorruptFile)
        }

        let bodyCount = Int(try reader.readUInt32())
        var result: [String: Body] = [:]
        result.reserveCapacity(bodyCount)

        for _ in 0..<bodyCount {
            let nameLength = Int(try reader.readUInt16())
            let nameData = try reader.readBytes(count: nameLength)
            guard let name = String(data: nameData, encoding: .utf8) else {
                throw CocoaError(.fileReadInapplicableStringEncoding)
            }
            let naifID = try reader.readInt32()
            let sampleCount = Int(try reader.readUInt32())
            guard sampleCount >= 2 else {
                throw CocoaError(.fileReadCorruptFile)
            }
            var samples: [Sample] = []
            samples.reserveCapacity(sampleCount)
            var previousEpoch = -Double.infinity

            for _ in 0..<sampleCount {
                let epoch = try reader.readDouble()
                let position = SIMD3(
                    try reader.readDouble(),
                    try reader.readDouble(),
                    try reader.readDouble()
                )
                let velocity = SIMD3(
                    try reader.readDouble(),
                    try reader.readDouble(),
                    try reader.readDouble()
                )
                guard
                    epoch.isFinite,
                    epoch > previousEpoch,
                    position.x.isFinite,
                    position.y.isFinite,
                    position.z.isFinite,
                    velocity.x.isFinite,
                    velocity.y.isFinite,
                    velocity.z.isFinite
                else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                samples.append(Sample(
                    unixSecondsUTC: epoch,
                    positionAU: position,
                    velocityAUPerDay: velocity
                ))
                previousEpoch = epoch
            }
            guard result[name] == nil else {
                throw CocoaError(.fileReadCorruptFile)
            }
            result[name] = Body(naifID: naifID, samples: samples)
        }
        guard reader.isAtEnd else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return result
    }
}

/// Central mission registry. Adding a mission asset here makes it available to
/// the mode layer without duplicating the replay reader or interpolation code.
enum MissionReplayStores {
    static let voyager1 = MissionReplayEphemerisStore(
        resourceName: "Voyager1SPICE",
        magic: "VGR1SPK1",
        spacecraftName: "Voyager 1",
        fallbackMissionStartDate: utcDate(1977, 9, 5, 13, 59)
    )
    static let voyager2 = MissionReplayEphemerisStore(
        resourceName: "Voyager2SPICE",
        magic: "VGR2SPK1",
        spacecraftName: "Voyager 2",
        fallbackMissionStartDate: utcDate(1977, 8, 20, 15, 31)
    )
    static let marsCuriosity = MissionReplayEphemerisStore(
        resourceName: "MarsCuriositySPICE",
        magic: "MSLSPK01",
        spacecraftName: "Mars Curiosity",
        fallbackMissionStartDate: utcDate(2011, 11, 26, 15, 51)
    )
    static let cassiniHuygens = MissionReplayEphemerisStore(
        resourceName: "CassiniHuygensSPICE",
        magic: "CASSPK01",
        spacecraftName: "Cassini-Huygens",
        fallbackMissionStartDate: utcDate(1997, 10, 15, 9, 26)
    )

    private static func utcDate(
        _ year: Int,
        _ month: Int,
        _ day: Int,
        _ hour: Int,
        _ minute: Int
    ) -> Date {
        var components = DateComponents()
        components.calendar = Calendar(identifier: .gregorian)
        components.timeZone = TimeZone(secondsFromGMT: 0)
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        return components.date ?? Date(timeIntervalSince1970: 0)
    }
}

/// Source compatibility for the existing Voyager 1 tests and any future code
/// that still refers to the original store name.
enum VoyagerSPICEEphemerisStore {
    static let shared = MissionReplayStores.voyager1
}

private struct BinaryReader {
    let data: Data
    private(set) var offset = 0
    var isAtEnd: Bool { offset == data.count }

    mutating func readBytes(count: Int) throws -> Data {
        guard count >= 0, offset + count <= data.count else {
            throw CocoaError(.fileReadCorruptFile)
        }
        defer { offset += count }
        return data.subdata(in: offset..<(offset + count))
    }

    mutating func readUInt16() throws -> UInt16 {
        UInt16(littleEndian: try readInteger(UInt16.self))
    }

    mutating func readUInt32() throws -> UInt32 {
        UInt32(littleEndian: try readInteger(UInt32.self))
    }

    mutating func readInt32() throws -> Int32 {
        Int32(bitPattern: try readUInt32())
    }

    mutating func readDouble() throws -> Double {
        Double(bitPattern: try readUInt64())
    }

    private mutating func readUInt64() throws -> UInt64 {
        UInt64(littleEndian: try readInteger(UInt64.self))
    }

    private mutating func readInteger<T>(_ type: T.Type) throws -> T {
        let count = MemoryLayout<T>.size
        guard offset + count <= data.count else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let value: T = data.withUnsafeBytes {
            $0.loadUnaligned(fromByteOffset: offset, as: T.self)
        }
        offset += count
        return value
    }
}
