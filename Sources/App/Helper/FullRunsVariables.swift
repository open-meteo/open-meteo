

enum FullRunsVariables {
    /// Function to select which variables that should be stored as full run data in `./data_run`
    /// Takes all surface variables below 200m and a selection of pressure levels
    static func includes(_ variable: String) -> Bool {
        if let level = variable.splitVariableAndLevel(unit: "hPa")?.level {
            return FullRunsVariables.pressureLevelsToKeep.contains(level)
        }
        if let height = variable.splitVariableAndLevel(unit: "m")?.level {
            return height <= 200
        }
        return true
    }

    /// Pressure levels to keep
    fileprivate static let pressureLevelsToKeep = [1000, 925, 850, 700, 600, 500, 400, 300, 250, 200, 150, 100, 50]
}


