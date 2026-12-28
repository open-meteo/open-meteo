import OmFileIO
import Foundation
import Vapor


/// Thread safe storage for downloading GRIB messages. Can be used to post process data.
actor VariablePerMemberStorage<V: Hashable & Sendable> {
    struct VariableAndMember: Hashable, Sendable {
        let variable: V
        let timestamp: Timestamp
        let member: Int

        func with(variable: V, timestamp: Timestamp? = nil) -> VariableAndMember {
            .init(variable: variable, timestamp: timestamp ?? self.timestamp, member: self.member)
        }

        var timestampAndMember: TimestampAndMember {
            return .init(timestamp: timestamp, member: member)
        }
    }

    struct TimestampAndMember: Equatable, Hashable {
        let timestamp: Timestamp
        let member: Int
    }

    var data = [VariableAndMember: Array2D]()

    init(data: [VariableAndMember: Array2D] = [VariableAndMember: Array2D]()) {
        self.data = data
    }

    func set(variable: V, timestamp: Timestamp, member: Int, data: Array2D) {
        self.data[.init(variable: variable, timestamp: timestamp, member: member)] = data
    }

    func get(variable: V, timestamp: Timestamp, member: Int) -> Array2D? {
        return data[.init(variable: variable, timestamp: timestamp, member: member)]
    }

    func get(_ variable: VariableAndMember) -> Array2D? {
        return data[variable]
    }
    
    func remove(variable: V, timestamp: Timestamp, member: Int) -> Array2D? {
        return remove(.init(variable: variable, timestamp: timestamp, member: member))
    }

    /// Remove a field atomically while retaining metadata carried by its variable key.
    func remove(timestamp: Timestamp, member: Int, matching: (V) -> Bool) -> (variable: V, data: Array2D)? {
        guard let key = data.keys.first(where: { $0.timestamp == timestamp && $0.member == member && matching($0.variable) }),
              let array = data.removeValue(forKey: key) else { return nil }
        return (key.variable, array)
    }

    func remove(_ variable: VariableAndMember) -> Array2D? {
        return data.removeValue(forKey: variable)
    }
}

extension VariablePerMemberStorage {
    func getAllRemoving(variables: [V], timestamp: Timestamp, member: Int) -> [Array2D]? {
        let keys = variables.map { VariableAndMember(variable: $0, timestamp: timestamp, member: member) }
        for key in keys {
            guard data.keys.contains(key) else { return nil }
        }
        
        var output: [Array2D] = .init()
        output.reserveCapacity(keys.count)
        for key in keys {
            output.append(data.removeValue(forKey: key)!)
        }
        return output
    }
    
    /// Get 2 variables at once and remove them from storage
    func getTwoRemoving(first: V, second: V) -> (first: Array2D, second: Array2D, timestamp: Timestamp, member: Int)? {
        for key in data.keys {
            guard
                key.variable == first,
                let secondData = data.removeValue(forKey: .init(variable: second, timestamp: key.timestamp, member: key.member)),
                let firstData = data.removeValue(forKey: key)
            else {
                continue
            }
            return (firstData, secondData, key.timestamp, key.member)
        }
        return nil
    }
    
    /// Get 2 variables at once and remove them from storage
    func getTwoRemoving(first: V, second: V, timestamp: Timestamp) -> (first: Array2D, second: Array2D, member: Int)? {
        for key in data.keys {
            guard
                key.variable == first,
                key.timestamp == timestamp,
                let secondData = data.removeValue(forKey: .init(variable: second, timestamp: timestamp, member: key.member)),
                let firstData = data.removeValue(forKey: key)
            else {
                continue
            }
            return (firstData, secondData, key.member)
        }
        return nil
    }
    
    /// Get 3 variables at once and remove them from storage
    func getThreeRemoving(first: V, second: V, third: V, timestamp: Timestamp) -> (first: Array2D, second: Array2D, third: Array2D, member: Int)? {
        for key in data.keys {
            guard
                key.variable == first,
                key.timestamp == timestamp,
                let secondKey = data.first(where: {$0.key.variable == second && $0.key.timestamp == timestamp && $0.key.member == key.member})?.key,
                let thirdKey = data.first(where: {$0.key.variable == third && $0.key.timestamp == timestamp && $0.key.member == key.member})?.key,
                let firstData = data.removeValue(forKey: key),
                let secondData = data.removeValue(forKey: secondKey),
                let thirdData = data.removeValue(forKey: thirdKey)
            else {
                continue
            }
            return (firstData, secondData, thirdData, key.member)
        }
        return nil
    }
    
    /// Get 4 variables at once and remove them from storage
    func getFourRemoving(first: V, second: V, third: V, fourth: V, timestamp: Timestamp) -> (first: Array2D, second: Array2D, third: Array2D, fourth: Array2D, member: Int)? {
        for key in data.keys {
            guard
                key.variable == first,
                key.timestamp == timestamp,
                let secondKey = data.first(where: {$0.key.variable == second && $0.key.timestamp == timestamp && $0.key.member == key.member})?.key,
                let thirdKey = data.first(where: {$0.key.variable == third && $0.key.timestamp == timestamp && $0.key.member == key.member})?.key,
                let fourthKey = data.first(where: {$0.key.variable == fourth && $0.key.timestamp == timestamp && $0.key.member == key.member})?.key,
                let firstData = data.removeValue(forKey: key),
                let secondData = data.removeValue(forKey: secondKey),
                let thirdData = data.removeValue(forKey: thirdKey),
                let fourthData = data.removeValue(forKey: fourthKey)
            else {
                continue
            }
            return (firstData, secondData, thirdData, fourthData, key.member)
        }
        return nil
    }
}

extension VariablePerMemberStorage {
    /// Generate elevation file
    /// - `elevation`: in metres
    /// - `landMask` 0 = sea, 1 = land. Fractions below 0.5 are considered sea.
    func generateElevationFile(elevation: V, landmask: V, domain: GenericDomain, application: Application, uploadQueues: [S3UploadQueue]) async throws {
        let elevationFile = domain.surfaceElevationFileOm
        if FileManager.default.fileExists(atPath: elevationFile.getFilePath()) {
            return
        }
        guard var elevation = self.data.first(where: { $0.key.variable == elevation })?.value.data,
              let landMask = self.data.first(where: { $0.key.variable == landmask })?.value.data else {
            return
        }

        try elevationFile.createDirectory()
        for i in elevation.indices {
            if elevation[i] >= 9000 {
                fatalError("Elevation greater 9000")
            }
            if landMask[i] < 0.5 {
                // mask sea
                elevation[i] = -999
            }
        }
        #if Xcode
        try Array2D(data: elevation, nx: domain.grid.nx, ny: domain.grid.ny).writeNetcdf(filename: domain.surfaceElevationFileOm.getFilePath().replacingOccurrences(of: ".om", with: ".nc"))
        #endif

        try await elevation.writeStaticOmFile(file: elevationFile, grid: domain.grid, application: application, uploadQueues: uploadQueues)
    }
    
    /// Lower freezing level or snowfall height below grid-cell elevation to adjust data to mixed terrain
    /// Use temperature to estimate freezing level height below ground. This is consistent with GFS
    /// https://github.com/open-meteo/open-meteo/issues/518#issuecomment-1827381843
    /// Note: snowfall height is NaN if snowfall height is at ground level
    nonisolated func correctIconSnowfallHeight(snowfallHeight: V, temperature2m: V, domainElevation: [Float], writer: OmSpatialTimestepWriter) async throws where V: GenericVariable {
        // Note: A for loop + remove is not thread safe due to reentrance issues
        while
            let t2m = await data.first(where: {$0.key.variable == temperature2m && $0.key.timestamp == writer.time}),
            var height = await remove(variable: snowfallHeight, timestamp: writer.time, member: t2m.key.member)
        {
            for i in height.data.indices {
                let freezingLevelHeight = height.data[i].isNaN ? max(0, domainElevation[i]) : height.data[i]
                let t = t2m.value.data[i]
                let newHeight = freezingLevelHeight - abs(-1 * t) * 0.7 * 100
                if newHeight <= domainElevation[i] {
                    height.data[i] = newHeight
                }
            }
            try await writer.write(member: t2m.key.member, variable: snowfallHeight, data: height.data)
        }
    }

    /// Sum up 2 variables
    func sumUp(var1: V, var2: V, outVariable: any GenericVariable, writer: OmSpatialTimestepWriter) async throws {
        for (t, handles) in self.data
            .groupedPreservedOrder(by: { $0.key.timestampAndMember }){
            guard
                t.timestamp == writer.time,
                let var1 = handles.first(where: { $0.key.variable == var1 }),
                let var2 = handles.first(where: { $0.key.variable == var2 }) else {
                continue
            }
            let sum = zip(var1.value.data, var2.value.data).map(+)
            try await writer.write(member: t.member, variable: outVariable, data: sum)
        }
    }
    
    /// Sum up 2 variables, and remove them from storage
    nonisolated func sumUpRemovingBoth(var1: V, var2: V, outVariable: any GenericVariable, writer: OmSpatialTimestepWriter) async throws {
        // Note: A for loop + remove is not thread safe due to reentrance issues
        while let (var1, var2, member) = await getTwoRemoving(first: var1, second: var2, timestamp: writer.time) {
            let sum = zip(var1.data, var2.data).map(+)
            try await writer.write(member: member, variable: outVariable, data: sum)
        }
    }
    
    /// Sum up rain, snow and graupel for total precipitation
    nonisolated func calculatePrecip(tgrp: V, tirf: V, tsnowp: V, outVariable: any GenericVariable, writer: OmSpatialTimestepWriter) async throws {
        while let (tgrp, tsnowp, tirf, member) = await getThreeRemoving(first: tgrp, second: tsnowp, third: tirf, timestamp: writer.time) {
            let precip = zip(tgrp.data, zip(tsnowp.data, tirf.data)).map({ $0 + $1.0 + $1.1 })
            try await writer.write(member: member, variable: outVariable, data: precip)
        }
    }
    
    /// Calculate snowfall water equivalent based on precipitation and frozen precipitation percent
    /// NCEP reports -50 when the frozen fraction is unavailable at the end of a step.
    /// Precipitation may have fallen earlier in the step, so estimate its phase from the 2 m temperature.
    /// Correct for rounding issues to prevent 0.1mm rain
    func calculateSnowfallAmount(precipitation: V, frozen_precipitation_percent: V, temperature_2m: V, outVariable: any GenericVariable, writer: OmSpatialTimestepWriter) async throws {
        let scalefactor = outVariable.scalefactor
        for (t, handles) in self.data.groupedPreservedOrder(by: { $0.key.timestampAndMember }) {
            guard
                t.timestamp == writer.time,
                let precipitation = handles.first(where: { $0.key.variable == precipitation }),
                let frozen_precipitation_percent = handles.first(where: { $0.key.variable == frozen_precipitation_percent }) else {
                continue
            }
            let temperatures = handles.first(where: { $0.key.variable == temperature_2m })?.value.data
            let snowWater = zip(frozen_precipitation_percent.value.data, precipitation.value.data).enumerated().map { i, values -> Float in
                let (frozenPercent, precip) = values
                if frozenPercent < 0 && precip > 0 {
                    guard let temperatures, temperatures.indices.contains(i), temperatures[i].isFinite else {
                        return .nan
                    }
                    return temperatures[i] < 0 ? precip : 0
                }
                let snowWater = min(max(frozenPercent / 100 * precip, 0), precip)
                let snowWaterScaled = round(snowWater * scalefactor) / scalefactor
                let precipScaled = round(precip * scalefactor) / scalefactor
                /// Calculate scaled rainfall amount
                let rainScaled = precipScaled - snowWaterScaled
                /// If frozen precip probability is >50%, but a small rain amount remains due to rounding (0.1mm rain), remove it
                /// Checking for 0.11 and 0.21 to prevent floating point issues
                return (frozenPercent >= 50 && precipScaled >= 0.21 && rainScaled <= 0.11) ? precip : snowWater
            }
            try await writer.write(member: t.member, variable: outVariable, data: snowWater)
        }
    }
    
    /// Calculate snow water equivalent from snow height and liquid ratio. Limit to precipitation amount. If domain elevation is higher than snowfall height, set snowfall amount to snow
    nonisolated func calculateSnowfallWaterEquivalent(snowfall: V, liquidRatio: V, precipitation: V, snowfallHeight: V, domainElevation: [Float], outVariable: any GenericVariable, writer: OmSpatialTimestepWriter) async throws {
        while let (snowfall, liquidRatio, precipitation, snowfallHeight, member) = await getFourRemoving(first: snowfall, second: liquidRatio, third: precipitation, fourth: snowfallHeight, timestamp: writer.time) {
            let waterEquivalent = zip(zip(snowfall.data, zip(snowfallHeight.data, domainElevation)), zip(liquidRatio.data, precipitation.data)).map({
                let liquidRatio = $1.0
                let precipitation = $1.1
                let snowfall = $0.0
                let snowfallHeight = $0.1.0
                let domainElevation = $0.1.1
                if snowfallHeight + 200 < domainElevation {
                    return precipitation
                }
                return liquidRatio <= 0 ? 0 : min(snowfall / liquidRatio * 10, precipitation)
            })
            try await writer.write(member: member, variable: outVariable, data: waterEquivalent)
        }
    }
    
    /// Calculate snow depth from snow depth water equivalent and snow density. Removes both after use.
    /// Expects water equivalent in mm
    /// Density in kg/m3
    nonisolated func calculateSnowDepth(density: V, waterEquivalent: V, outVariable: any GenericVariable, writer: OmSpatialTimestepWriter) async throws {
        while let (density, water, member) = await getTwoRemoving(first: density, second: waterEquivalent, timestamp: writer.time) {
            let height = zip(water.data, density.data).map(/)
            try await writer.write(member: member, variable: outVariable, data: height)
        }
    }
}
