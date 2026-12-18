import OmFileIO

struct VariableAndPreviousDay: RawRepresentableString {
    let variable: ForecastSurfaceVariable
    let previousDay: Int

    init(_ variable: ForecastSurfaceVariable, _ previousDay: Int) {
        self.variable = variable
        self.previousDay = previousDay
    }

    init?(rawValue: String) {
        if let marker = rawValue.rangeFast(of: "_previous_day") {
            guard let previousDay = Int(rawValue[marker.upperBound...]),
                let variable = ForecastSurfaceVariable(rawValue: String(rawValue[..<marker.lowerBound]))
            else {
                return nil
            }
            self.init(variable, previousDay)
            return
        }
        guard let variable = ForecastSurfaceVariable(rawValue: rawValue) else {
            return nil
        }
        self.init(variable, 0)
    }

    var rawValue: String {
        if previousDay == 0 {
            return variable.rawValue
        }
        return "\(variable.rawValue)_previous_day\(previousDay)"
    }

    init(from decoder: Decoder) throws {
        fatalError()
    }

    func encode(to encoder: Encoder) throws {
        var e = encoder.singleValueContainer()
        try e.encode(rawValue)
    }
}

extension VariableAndPreviousDay: Hashable, Equatable {}

extension VariableAndPreviousDay: GenericVariableMixable {
    var requiresStoredData: Bool {
        variable.requiresStoredData
    }
}
