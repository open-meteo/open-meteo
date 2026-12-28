import OmTime

/// Retain the preceding cumulative grid separately for each stored field and member.
actor GribDeaverager {
    enum HistoryKey: Hashable {
        case stored(WeatherField.StorageKey, member: Int)
        /// For raw GRIB inputs with a dedicated deaverager per variable and level.
        case singleSeries
    }

    private(set) var data: [HistoryKey: (step: Int, data: [Float])]

    func lastStep(_ variable: some WeatherFieldProviding, _ member: Int) -> Int? {
        data[.stored(variable.weatherField.storageKey, member: member)]?.step
    }

    /// Release the final cumulative field after its variable/member is complete.
    func remove(variable: some WeatherFieldProviding, member: Int) {
        data.removeValue(forKey: .stored(variable.weatherField.storageKey, member: member))
    }

    /// Make a deep copy
    func copy() -> GribDeaverager {
        return .init(data: data)
    }

    init(data: [HistoryKey: (step: Int, data: [Float])] = .init()) {
        self.data = data
    }
    
    /// Returns false if step should be skipped.
    func deaccumulateIfRequired(variable: some WeatherFieldProviding, member: Int, stepType: String, stepRange: String, array2d: inout Array2D, nConcurrent: Int = 4) async -> Bool {
        if stepType != "accum" && stepType != "avg" { return true }
        guard let (start, end) = stepRange.splitTo2Integer() else { return false }
        return await deaccumulateIfRequired(variable: variable, member: member, stepType: stepType, startStep: start, currentStep: end, array2d: &array2d, nConcurrent: nConcurrent)
    }

    /// Numeric intervals must use the same unit for every step of a variable/member stream.
    /// Callers process timesteps for each variable/member in order; only spatial work runs concurrently.
    func deaccumulateIfRequired(variable: some WeatherFieldProviding, member: Int, stepType: String, startStep: Int, currentStep: Int, array2d: inout Array2D, nConcurrent: Int = 4) async -> Bool {
        return await deaccumulate(key: .stored(variable.weatherField.storageKey, member: member), stepType: stepType, startStep: startStep, currentStep: currentStep, array2d: &array2d, nConcurrent: nConcurrent)
    }

    func deaccumulateSingleSeries(stepType: String, stepRange: String, grib2d: inout GribArray2D) async -> Bool {
        if stepType != "accum" && stepType != "avg" { return true }
        guard let (start, end) = stepRange.splitTo2Integer() else { return false }
        return await deaccumulate(key: .singleSeries, stepType: stepType, startStep: start, currentStep: end, array2d: &grib2d.array, nConcurrent: 4)
    }

    private func deaccumulate(key: HistoryKey, stepType: String, startStep: Int, currentStep: Int, array2d: inout Array2D, nConcurrent: Int) async -> Bool {
        precondition(nConcurrent > 0)
        guard stepType == "accum" || stepType == "avg" else { return true }
        guard startStep != currentStep else { return false }
        // Retain the original cumulative field before the output array is modified.
        let previous = data.updateValue((currentStep, array2d.data), forKey: key)
        // First timesteps and interval resets do not need deaccumulation.
        guard let previous, previous.step != startStep, currentStep > previous.step else { return true }
        precondition(previous.data.count == array2d.data.count)
        guard !array2d.data.isEmpty else { return true }
        await deaccumulateConcurrent(&array2d.data, previous: previous.data, count: previous.data.count, isAverage: stepType == "avg", delta: Float(currentStep - startStep), previousDelta: Float(previous.step - startStep), nConcurrent: nConcurrent)
        return true
    }

    private func deaccumulateConcurrent(_ values: UnsafeMutablePointer<Float>, previous: UnsafePointer<Float>, count: Int, isAverage: Bool, delta: Float, previousDelta: Float, nConcurrent: Int) async {
        // Array-to-pointer conversions keep both buffers alive until every worker has finished.
        nonisolated(unsafe) let output = values
        let input = previous
        let workers = min(nConcurrent, count)
        await withTaskGroup(of: Void.self) { group in
            for worker in 0..<workers {
                let range = (count * worker / workers)..<(count * (worker + 1) / workers)
                group.addTask {
                    if isAverage {
                        for i in range {
                            output[i] = (output[i] * delta - input[i] * previousDelta) / (delta - previousDelta)
                        }
                    } else {
                        for i in range {
                            output[i] -= input[i]
                        }
                    }
                }
            }
            await group.waitForAll()
        }
    }

    /// Returns false if step should be skipped.
    func deaccumulateIfRequired(variable: some WeatherFieldProviding, member: Int, stepType: String, stepRange: String, grib2d: inout GribArray2D, nConcurrent: Int = 4) async -> Bool {
        return await deaccumulateIfRequired(variable: variable, member: member, stepType: stepType, stepRange: stepRange, array2d: &grib2d.array, nConcurrent: nConcurrent)
    }
}
