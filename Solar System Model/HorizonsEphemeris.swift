import Foundation
import SceneKit
import simd

struct EphemerisSample: Codable, Sendable {
    let julianDayTDB: Double
    let calendarDateTDB: String
    let positionAU: SIMD3<Double>
    let velocityAUPerDay: SIMD3<Double>
}

struct BodyEphemeris: Codable, Sendable {
    let bodyID: String
    let bodyName: String
    let centerID: String
    let samples: [EphemerisSample]

    enum CodingKeys: String, CodingKey {
        case bodyID
        case bodyName
        case centerID
        case samples
    }

    nonisolated init(
        bodyID: String,
        bodyName: String,
        centerID: String,
        samples: [EphemerisSample]
    ) {
        self.bodyID = bodyID
        self.bodyName = bodyName
        self.centerID = centerID
        self.samples = samples
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        bodyID = try container.decode(String.self, forKey: .bodyID)
        bodyName = try container.decode(String.self, forKey: .bodyName)
        centerID = try container.decode(String.self, forKey: .centerID)
        samples = try container.decode([EphemerisSample].self, forKey: .samples)
    }

    func state(at julianDayTDB: Double) -> EphemerisState? {
        guard samples.count >= 2 else { return nil }
        if julianDayTDB <= samples[0].julianDayTDB {
            return EphemerisState(sample: samples[0])
        }
        if julianDayTDB >= samples[samples.count - 1].julianDayTDB {
            return EphemerisState(sample: samples[samples.count - 1])
        }

        var low = 0
        var high = samples.count - 1
        while high - low > 1 {
            let mid = (low + high) / 2
            if samples[mid].julianDayTDB <= julianDayTDB {
                low = mid
            } else {
                high = mid
            }
        }

        let first = samples[low]
        let second = samples[high]
        let span = second.julianDayTDB - first.julianDayTDB
        guard span > 0 else { return EphemerisState(sample: first) }

        let t = (julianDayTDB - first.julianDayTDB) / span
        let position = hermitePosition(
            first.positionAU,
            first.velocityAUPerDay,
            second.positionAU,
            second.velocityAUPerDay,
            t,
            span
        )
        let velocity = first.velocityAUPerDay + (second.velocityAUPerDay - first.velocityAUPerDay) * t
        return EphemerisState(positionAU: position, velocityAUPerDay: velocity)
    }

    private func hermitePosition(
        _ p0: SIMD3<Double>,
        _ v0: SIMD3<Double>,
        _ p1: SIMD3<Double>,
        _ v1: SIMD3<Double>,
        _ t: Double,
        _ durationDays: Double
    ) -> SIMD3<Double> {
        let t2 = t * t
        let t3 = t2 * t
        let h00 = 2 * t3 - 3 * t2 + 1
        let h10 = t3 - 2 * t2 + t
        let h01 = -2 * t3 + 3 * t2
        let h11 = t3 - t2
        return h00 * p0 + h10 * durationDays * v0 + h01 * p1 + h11 * durationDays * v1
    }
}

struct EphemerisState: Sendable {
    let positionAU: SIMD3<Double>
    let velocityAUPerDay: SIMD3<Double>

    init(positionAU: SIMD3<Double>, velocityAUPerDay: SIMD3<Double>) {
        self.positionAU = positionAU
        self.velocityAUPerDay = velocityAUPerDay
    }

    init(sample: EphemerisSample) {
        positionAU = sample.positionAU
        velocityAUPerDay = sample.velocityAUPerDay
    }
}

/// A two-body osculating orbit reconstructed from one Horizons position and
/// velocity vector. The same orbit supplies both rendered body positions and
/// the visible guide, so a body cannot drift away from its ring.
struct PredictedOrbit: Sendable {
    let epochJulianDayTDB: Double
    let semiMajorAxisAU: Double
    let eccentricity: Double
    let meanAnomalyAtEpoch: Double
    let meanMotionRadiansPerDay: Double
    let periapsisDirection: SIMD3<Double>
    let transverseDirection: SIMD3<Double>

    init?(sample: EphemerisSample, gravitationalParameterAU3PerDay2 mu: Double) {
        let position = sample.positionAU
        let velocity = sample.velocityAUPerDay
        let radius = simd_length(position)
        let speedSquared = simd_length_squared(velocity)
        guard radius > 0, mu > 0 else { return nil }

        let angularMomentum = simd_cross(position, velocity)
        let angularMomentumLength = simd_length(angularMomentum)
        guard angularMomentumLength > 0 else { return nil }

        let eccentricityVector = simd_cross(velocity, angularMomentum) / mu - position / radius
        let eccentricity = simd_length(eccentricityVector)
        let specificEnergy = speedSquared / 2 - mu / radius
        guard specificEnergy < 0, eccentricity < 1 else { return nil }

        let semiMajorAxis = -mu / (2 * specificEnergy)
        guard semiMajorAxis.isFinite, semiMajorAxis > 0 else { return nil }

        let normal = angularMomentum / angularMomentumLength
        let periapsis: SIMD3<Double>
        if eccentricity > 1e-10 {
            periapsis = eccentricityVector / eccentricity
        } else {
            periapsis = position / radius
        }
        let transverse = simd_normalize(simd_cross(normal, periapsis))
        let ellipseScale = sqrt(max(1 - eccentricity * eccentricity, 0))
        let cosE = simd_dot(position, periapsis) / semiMajorAxis + eccentricity
        let sinE = simd_dot(position, transverse) / (semiMajorAxis * max(ellipseScale, 1e-12))
        let eccentricAnomaly = atan2(sinE, cosE)

        epochJulianDayTDB = sample.julianDayTDB
        semiMajorAxisAU = semiMajorAxis
        self.eccentricity = eccentricity
        meanAnomalyAtEpoch = eccentricAnomaly - eccentricity * sin(eccentricAnomaly)
        meanMotionRadiansPerDay = sqrt(mu / (semiMajorAxis * semiMajorAxis * semiMajorAxis))
        periapsisDirection = periapsis
        transverseDirection = transverse
    }

    func state(at julianDayTDB: Double) -> EphemerisState {
        let meanAnomaly = normalizedAngle(
            meanAnomalyAtEpoch + meanMotionRadiansPerDay * (julianDayTDB - epochJulianDayTDB)
        )
        let eccentricAnomaly = solveEccentricAnomaly(meanAnomaly)
        let ellipseScale = sqrt(max(1 - eccentricity * eccentricity, 0))
        let cosE = cos(eccentricAnomaly)
        let sinE = sin(eccentricAnomaly)
        let position =
            semiMajorAxisAU * (cosE - eccentricity) * periapsisDirection +
            semiMajorAxisAU * ellipseScale * sinE * transverseDirection
        let denominator = max(1 - eccentricity * cosE, 1e-12)
        let velocity =
            (-semiMajorAxisAU * meanMotionRadiansPerDay * sinE / denominator) * periapsisDirection +
            (semiMajorAxisAU * meanMotionRadiansPerDay * ellipseScale * cosE / denominator) * transverseDirection
        return EphemerisState(positionAU: position, velocityAUPerDay: velocity)
    }

    func ringPositions(sampleCount: Int) -> [SIMD3<Double>] {
        guard sampleCount >= 3 else { return [] }
        let ellipseScale = sqrt(max(1 - eccentricity * eccentricity, 0))
        return (0...sampleCount).map { index in
            let eccentricAnomaly = Double(index) / Double(sampleCount) * .pi * 2
            return
                semiMajorAxisAU * (cos(eccentricAnomaly) - eccentricity) * periapsisDirection +
                semiMajorAxisAU * ellipseScale * sin(eccentricAnomaly) * transverseDirection
        }
    }

    private func solveEccentricAnomaly(_ meanAnomaly: Double) -> Double {
        var eccentricAnomaly = eccentricity < 0.8 ? meanAnomaly : .pi
        for _ in 0..<12 {
            let function = eccentricAnomaly - eccentricity * sin(eccentricAnomaly) - meanAnomaly
            let derivative = 1 - eccentricity * cos(eccentricAnomaly)
            eccentricAnomaly -= function / max(derivative, 1e-12)
        }
        return eccentricAnomaly
    }

    private func normalizedAngle(_ angle: Double) -> Double {
        let fullTurn = Double.pi * 2
        let remainder = angle.truncatingRemainder(dividingBy: fullTurn)
        return remainder >= 0 ? remainder : remainder + fullTurn
    }
}

struct SolarSystemEphemerisCache: Codable, Sendable {
    let routeVersion: Int
    let generatedAt: Date
    let startJulianDayTDB: Double
    let stopJulianDayTDB: Double
    let stepHours: Int
    let bodies: [String: BodyEphemeris]

    enum CodingKeys: String, CodingKey {
        case routeVersion
        case generatedAt
        case startJulianDayTDB
        case stopJulianDayTDB
        case stepHours
        case bodies
    }

    nonisolated init(
        routeVersion: Int,
        generatedAt: Date,
        startJulianDayTDB: Double,
        stopJulianDayTDB: Double,
        stepHours: Int,
        bodies: [String: BodyEphemeris]
    ) {
        self.routeVersion = routeVersion
        self.generatedAt = generatedAt
        self.startJulianDayTDB = startJulianDayTDB
        self.stopJulianDayTDB = stopJulianDayTDB
        self.stepHours = stepHours
        self.bodies = bodies
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        routeVersion = try container.decodeIfPresent(Int.self, forKey: .routeVersion) ?? 0
        generatedAt = try container.decode(Date.self, forKey: .generatedAt)
        startJulianDayTDB = try container.decode(Double.self, forKey: .startJulianDayTDB)
        stopJulianDayTDB = try container.decode(Double.self, forKey: .stopJulianDayTDB)
        stepHours = try container.decode(Int.self, forKey: .stepHours)
        bodies = try container.decode([String: BodyEphemeris].self, forKey: .bodies)
    }

    var isUsable: Bool {
        routeVersion == SolarSystemEphemerisStore.routeVersion &&
        !bodies.isEmpty &&
        SolarSystemEphemerisStore.requiredBodyNames.allSatisfy {
            (bodies[$0]?.samples.count ?? 0) >= 2
        }
    }
}

@MainActor
final class SolarSystemEphemerisStore {
    static let shared = SolarSystemEphemerisStore()

    private(set) var cache: SolarSystemEphemerisCache?
    private var predictedOrbits: [String: PredictedOrbit] = [:]
    private var refreshTask: Task<Void, Never>?

    private init() {
        cache = try? Self.loadCache()
        rebuildPredictedOrbits()
    }

    var hasUsableFreshCache: Bool {
        guard let cache else { return false }
        return cache.isUsable && Date().timeIntervalSince(cache.generatedAt) < Self.refreshInterval
    }

    var hasUsableCache: Bool {
        cache?.isUsable == true
    }

    func state(for bodyName: String, date: Date) -> EphemerisState? {
        predictedOrbits[bodyName]?.state(at: Self.julianDayTDB(for: date))
    }

    func sceneSpeedAUPerSecond(for bodyName: String, date: Date) -> CGFloat? {
        guard let velocity = sceneVelocityAUPerDay(for: bodyName, date: date) else { return nil }
        return CGFloat(simd_length(velocity) / 86_400.0)
    }

    private func sceneVelocityAUPerDay(for bodyName: String, date: Date) -> SIMD3<Double>? {
        guard let state = state(for: bodyName, date: date) else { return nil }
        var velocity = state.velocityAUPerDay

        if let centerID = cache?.bodies[bodyName]?.centerID,
           centerID != "10",
           let centerName = Self.bodyName(forHorizonsCenterID: centerID),
           let centerVelocity = sceneVelocityAUPerDay(for: centerName, date: date) {
            velocity += centerVelocity
        }

        return velocity
    }

    func scenePosition(for bodyName: String, date: Date) -> SCNVector3? {
        guard let state = state(for: bodyName, date: date) else { return nil }
        let localPosition = Self.scenePosition(fromHorizonsEclipticAU: state.positionAU)
        guard let centerID = cache?.bodies[bodyName]?.centerID,
              centerID != "10"
        else { return localPosition }
        guard
            let centerName = Self.bodyName(forHorizonsCenterID: centerID),
            let centerPosition = scenePosition(for: centerName, date: date)
        else { return nil }
        return SCNVector3(
            centerPosition.x + localPosition.x,
            centerPosition.y + localPosition.y,
            centerPosition.z + localPosition.z
        )
    }

    func scenePosition(for bodyName: String, date: Date, relativeTo centerBodyName: String) -> SCNVector3? {
        guard
            let bodyPosition = scenePosition(for: bodyName, date: date),
            let centerPosition = scenePosition(for: centerBodyName, date: date)
        else { return nil }

        return SCNVector3(
            bodyPosition.x - centerPosition.x,
            bodyPosition.y - centerPosition.y,
            bodyPosition.z - centerPosition.z
        )
    }

    func orbitRingPositions(for bodyName: String, sampleCount: Int = 720) -> [SCNVector3] {
        guard let orbit = predictedOrbits[bodyName] else { return [] }
        return orbit.ringPositions(sampleCount: sampleCount).map(Self.scenePosition(fromHorizonsEclipticAU:))
    }

    func refreshIfNeeded() {
        guard refreshTask == nil else { return }
        if let cache, Date().timeIntervalSince(cache.generatedAt) < Self.refreshInterval {
            return
        }

        refreshTask = Task {
            defer { refreshTask = nil }
            do {
                let refreshed = try await Self.fetchCache(progress: nil)
                cache = refreshed
                rebuildPredictedOrbits()
                try Self.saveCache(refreshed)
            } catch {
                // Keep the existing local cache or the mathematical fallback scene.
            }
        }
    }

    func prepareForSimulation(progress: @escaping @MainActor (Int, Int, String) -> Void) async throws {
        // Cache age determines when to refresh, not whether the app can open.
        // Horizons is a remote service with connection/rate limits; rejecting
        // a complete stale cache made any transient API response fatal during
        // startup. Launch from valid data and refresh it independently.
        if hasUsableCache {
            progress(Self.bodyRequests.count, Self.bodyRequests.count, "Ready")
            refreshIfNeeded()
            return
        }

        let refreshed = try await Self.fetchCache(progress: progress)
        guard refreshed.isUsable else { throw CocoaError(.fileReadCorruptFile) }
        cache = refreshed
        rebuildPredictedOrbits()
        try Self.saveCache(refreshed)
    }

    private func rebuildPredictedOrbits() {
        predictedOrbits.removeAll(keepingCapacity: true)
        guard let cache else { return }
        let referenceJulianDay = Self.julianDayTDB(for: cache.generatedAt)
        for (name, body) in cache.bodies {
            guard
                let mu = Self.gravitationalParameterAU3PerDay2(forCenterID: body.centerID),
                let sample = body.samples.min(by: {
                    abs($0.julianDayTDB - referenceJulianDay) < abs($1.julianDayTDB - referenceJulianDay)
                }),
                let orbit = PredictedOrbit(sample: sample, gravitationalParameterAU3PerDay2: mu)
            else { continue }
            predictedOrbits[name] = orbit
        }
    }

    private static let refreshInterval: TimeInterval = 10 * 24 * 60 * 60
    static let routeVersion = 4
    private static let cacheFileName = "horizons_ephemeris_cache.json"
    private static let stepHours = 6
    private static let lookBackDays = 30
    private static let lookAheadYears = 5

    private struct BodyRequest: Sendable {
        let name: String
        let id: String
        var centerID = "10"
    }

    static var requiredBodyNames: [String] {
        bodyRequests.map(\.name)
    }

    private static let bodyRequests: [BodyRequest] = [
        BodyRequest(name: "Mercury", id: "199"),
        BodyRequest(name: "Venus", id: "299"),
        BodyRequest(name: "Earth", id: "399"),
        BodyRequest(name: "Moon", id: "301", centerID: "399"),
        BodyRequest(name: "Mars", id: "499"),
        BodyRequest(name: "Phobos", id: "401", centerID: "499"),
        BodyRequest(name: "Deimos", id: "402", centerID: "499"),
        BodyRequest(name: "Jupiter", id: "599"),
        BodyRequest(name: "Io", id: "501", centerID: "599"),
        BodyRequest(name: "Europa", id: "502", centerID: "599"),
        BodyRequest(name: "Ganymede", id: "503", centerID: "599"),
        BodyRequest(name: "Callisto", id: "504", centerID: "599"),
        BodyRequest(name: "Amalthea", id: "505", centerID: "599"),
        BodyRequest(name: "Himalia", id: "506", centerID: "599"),
        BodyRequest(name: "Elara", id: "507", centerID: "599"),
        BodyRequest(name: "Pasiphae", id: "508", centerID: "599"),
        BodyRequest(name: "Thebe", id: "514", centerID: "599"),
        BodyRequest(name: "Metis", id: "516", centerID: "599"),
        BodyRequest(name: "Saturn", id: "699"),
        BodyRequest(name: "Mimas", id: "601", centerID: "699"),
        BodyRequest(name: "Enceladus", id: "602", centerID: "699"),
        BodyRequest(name: "Tethys", id: "603", centerID: "699"),
        BodyRequest(name: "Dione", id: "604", centerID: "699"),
        BodyRequest(name: "Rhea", id: "605", centerID: "699"),
        BodyRequest(name: "Titan", id: "606", centerID: "699"),
        BodyRequest(name: "Hyperion", id: "607", centerID: "699"),
        BodyRequest(name: "Iapetus", id: "608", centerID: "699"),
        BodyRequest(name: "Phoebe", id: "609", centerID: "699"),
        BodyRequest(name: "Janus", id: "610", centerID: "699"),
        BodyRequest(name: "Uranus", id: "799"),
        BodyRequest(name: "Miranda", id: "705", centerID: "799"),
        BodyRequest(name: "Ariel", id: "701", centerID: "799"),
        BodyRequest(name: "Umbriel", id: "702", centerID: "799"),
        BodyRequest(name: "Titania", id: "703", centerID: "799"),
        BodyRequest(name: "Oberon", id: "704", centerID: "799"),
        BodyRequest(name: "Neptune", id: "899"),
        BodyRequest(name: "Triton", id: "801", centerID: "899"),
        BodyRequest(name: "Nereid", id: "802", centerID: "899"),
        BodyRequest(name: "Naiad", id: "803", centerID: "899"),
        BodyRequest(name: "Thalassa", id: "804", centerID: "899"),
        BodyRequest(name: "Despina", id: "805", centerID: "899"),
        BodyRequest(name: "Galatea", id: "806", centerID: "899"),
        BodyRequest(name: "Larissa", id: "807", centerID: "899"),
        BodyRequest(name: "Proteus", id: "808", centerID: "899"),
        BodyRequest(name: "Hippocamp", id: "814", centerID: "899")
    ]

    private static func fetchCache(progress: (@MainActor (Int, Int, String) -> Void)?) async throws -> SolarSystemEphemerisCache {
        let now = Date()
        let startDate = Calendar(identifier: .gregorian).date(byAdding: .day, value: -lookBackDays, to: now) ?? now
        let stopDate = Calendar(identifier: .gregorian).date(byAdding: .year, value: lookAheadYears, to: now) ?? now
        var bodies: [String: BodyEphemeris] = [:]
        var completedCount = 0
        // Keep concurrency deliberately low. Horizons currently applies lower
        // API connection/rate limits, and each request contains five years of
        // vectors. A six-request burst could return an HTML throttle response
        // that the old loader tried to decode as JSON.
        let batchSize = 2

        for batchStart in stride(from: 0, to: bodyRequests.count, by: batchSize) {
            let batchEnd = min(batchStart + batchSize, bodyRequests.count)
            let batch = Array(bodyRequests[batchStart..<batchEnd])
            progress?(completedCount, bodyRequests.count, batch.map(\.name).joined(separator: ", "))

            try await withThrowingTaskGroup(of: BodyEphemeris.self) { group in
                for request in batch {
                    group.addTask {
                        let samples = try await fetchSamples(
                            name: request.name,
                            id: request.id,
                            centerID: request.centerID,
                            startDate: startDate,
                            stopDate: stopDate,
                            stepSize: "\(stepHours) h"
                        )
                        return BodyEphemeris(
                            bodyID: request.id,
                            bodyName: request.name,
                            centerID: request.centerID,
                            samples: samples
                        )
                    }
                }

                for try await body in group {
                    bodies[body.bodyName] = body
                    completedCount += 1
                    progress?(completedCount, bodyRequests.count, body.bodyName)
                }
            }
        }

        return SolarSystemEphemerisCache(
            routeVersion: routeVersion,
            generatedAt: now,
            startJulianDayTDB: julianDayTDB(for: startDate),
            stopJulianDayTDB: julianDayTDB(for: stopDate),
            stepHours: stepHours,
            bodies: bodies
        )
    }

    nonisolated private static func fetchSamples(
        name: String,
        id: String,
        centerID: String,
        startDate: Date,
        stopDate: Date,
        stepSize: String
    ) async throws -> [EphemerisSample] {
        let maximumAttempts = 4
        for attempt in 0..<maximumAttempts {
            do {
                return try await fetchSamplesOnce(
                    name: name,
                    id: id,
                    centerID: centerID,
                    startDate: startDate,
                    stopDate: stopDate,
                    stepSize: stepSize
                )
            } catch {
                guard attempt + 1 < maximumAttempts else { throw error }
                let delayNanoseconds = UInt64(1 << attempt) * 1_000_000_000
                try await Task.sleep(nanoseconds: delayNanoseconds)
            }
        }
        throw HorizonsLoadingError.invalidResponse(name)
    }

    nonisolated private static func fetchSamplesOnce(
        name: String,
        id: String,
        centerID: String,
        startDate: Date,
        stopDate: Date,
        stepSize: String
    ) async throws -> [EphemerisSample] {
        var components = URLComponents(string: "https://ssd.jpl.nasa.gov/api/horizons.api")!
        components.queryItems = [
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "COMMAND", value: "'\(id)'"),
            URLQueryItem(name: "OBJ_DATA", value: "'NO'"),
            URLQueryItem(name: "MAKE_EPHEM", value: "'YES'"),
            URLQueryItem(name: "EPHEM_TYPE", value: "'VECTORS'"),
            URLQueryItem(name: "CENTER", value: "'500@\(centerID)'"),
            URLQueryItem(name: "START_TIME", value: "'\(horizonsDate(startDate))'"),
            URLQueryItem(name: "STOP_TIME", value: "'\(horizonsDate(stopDate))'"),
            URLQueryItem(name: "STEP_SIZE", value: "'\(stepSize)'"),
            URLQueryItem(name: "OUT_UNITS", value: "'AU-D'"),
            URLQueryItem(name: "REF_PLANE", value: "'ECLIPTIC'"),
            URLQueryItem(name: "REF_SYSTEM", value: "'ICRF'"),
            URLQueryItem(name: "VEC_TABLE", value: "'3'"),
            URLQueryItem(name: "CSV_FORMAT", value: "'YES'"),
            URLQueryItem(name: "VEC_CORR", value: "'NONE'"),
            URLQueryItem(name: "TIME_TYPE", value: "'TDB'")
        ]

        let (data, urlResponse) = try await URLSession.shared.data(from: components.url!)
        guard let httpResponse = urlResponse as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode)
        else {
            let statusCode = (urlResponse as? HTTPURLResponse)?.statusCode ?? -1
            throw HorizonsLoadingError.httpStatus(statusCode, name)
        }

        let response = try JSONDecoder().decode(HorizonsResponse.self, from: data)
        guard let result = response.result else {
            throw HorizonsLoadingError.serviceMessage(
                response.error ?? response.message ?? "No result returned",
                name
            )
        }
        let samples = parseSamples(from: result)
        guard samples.count >= 2 else {
            throw HorizonsLoadingError.invalidResponse(name)
        }
        return samples
    }

    nonisolated private static func parseSamples(from result: String) -> [EphemerisSample] {
        guard
            let startRange = result.range(of: "$$SOE"),
            let endRange = result.range(of: "$$EOE")
        else { return [] }

        return result[startRange.upperBound..<endRange.lowerBound]
            .split(separator: "\n")
            .compactMap { line -> EphemerisSample? in
                let columns = line.split(separator: ",", omittingEmptySubsequences: false)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                guard columns.count >= 8,
                      let jd = Double(columns[0]),
                      let x = Double(columns[2]),
                      let y = Double(columns[3]),
                      let z = Double(columns[4]),
                      let vx = Double(columns[5]),
                      let vy = Double(columns[6]),
                      let vz = Double(columns[7])
                else { return nil }

                return EphemerisSample(
                    julianDayTDB: jd,
                    calendarDateTDB: columns[1],
                    positionAU: SIMD3(x, y, z),
                    velocityAUPerDay: SIMD3(vx, vy, vz)
                )
            }
    }

    private static func loadCache() throws -> SolarSystemEphemerisCache {
        let data = try Data(contentsOf: cacheURL())
        let cache = try JSONDecoder().decode(SolarSystemEphemerisCache.self, from: data)
        guard cache.isUsable else { throw CocoaError(.fileReadCorruptFile) }
        return cache
    }

    private static func saveCache(_ cache: SolarSystemEphemerisCache) throws {
        let url = try cacheURL()
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(cache).write(to: url, options: [.atomic])
    }

    private static func cacheURL() throws -> URL {
        let directory = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        return directory
            .appendingPathComponent("Solar System Model", isDirectory: true)
            .appendingPathComponent(cacheFileName)
    }

    nonisolated private static func horizonsDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MMM-dd HH:mm"
        return formatter.string(from: date)
    }

    private static func julianDayTDB(for date: Date) -> Double {
        date.timeIntervalSince1970 / 86_400.0 + 2_440_587.5
    }

    static func scenePosition(fromHorizonsEclipticAU position: SIMD3<Double>) -> SCNVector3 {
        SCNVector3(CGFloat(position.x), CGFloat(position.z), CGFloat(position.y))
    }

    private static func bodyName(forHorizonsCenterID centerID: String) -> String? {
        switch centerID {
        case "10": return "Sun"
        case "399": return "Earth"
        case "499": return "Mars"
        case "599": return "Jupiter"
        case "699": return "Saturn"
        case "799": return "Uranus"
        case "899": return "Neptune"
        default: return nil
        }
    }

    private static func gravitationalParameterAU3PerDay2(forCenterID centerID: String) -> Double? {
        // JPL system GM values in km^3/s^2, converted to AU^3/day^2.
        let gmKilometers3PerSecond2: Double
        switch centerID {
        case "10": gmKilometers3PerSecond2 = 132_712_440_041.9394
        case "399": gmKilometers3PerSecond2 = 398_600.435507
        case "499": gmKilometers3PerSecond2 = 42_828.375816
        case "599": gmKilometers3PerSecond2 = 126_712_764.1
        case "699": gmKilometers3PerSecond2 = 37_940_584.8418
        case "799": gmKilometers3PerSecond2 = 5_794_556.4
        case "899": gmKilometers3PerSecond2 = 6_836_527.10058
        default: return nil
        }
        let kilometersPerAU = 149_597_870.7
        return gmKilometers3PerSecond2 * 86_400 * 86_400 /
            (kilometersPerAU * kilometersPerAU * kilometersPerAU)
    }

    private static func distanceBetween(_ first: SCNVector3, _ second: SCNVector3) -> CGFloat {
        let x = first.x - second.x
        let y = first.y - second.y
        let z = first.z - second.z
        return sqrt(x * x + y * y + z * z)
    }

    nonisolated private struct HorizonsResponse: Decodable, Sendable {
        let result: String?
        let error: String?
        let message: String?
    }

    nonisolated private enum HorizonsLoadingError: LocalizedError {
        case httpStatus(Int, String)
        case serviceMessage(String, String)
        case invalidResponse(String)

        var errorDescription: String? {
            switch self {
            case .httpStatus(let code, let body):
                return "JPL Horizons returned HTTP \(code) while loading \(body)."
            case .serviceMessage(let message, let body):
                return "JPL Horizons could not load \(body): \(message)"
            case .invalidResponse(let body):
                return "JPL Horizons returned incomplete vector data for \(body)."
            }
        }
    }
}
