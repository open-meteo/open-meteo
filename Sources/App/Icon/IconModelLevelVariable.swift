/// Variables stored separately because their delivery can lag behind surface and pressure fields.
struct IconModelLevelVariable: GenericVariable {
    let variable: IconSurfaceVariable

    static func fromWeather(_ key: WeatherVariable) -> Self? {
        Self(variable: IconSurfaceVariable.fromWeather(key))
    }

    init?(rawValue: String) {
        self.init(variable: IconSurfaceVariable(rawValue: rawValue))
    }

    private init?(variable: IconSurfaceVariable?) {
        guard let variable,
              IconDownloadDomains.icon.getVarAndLevel(variable)?.cat == "model-level" else {
            return nil
        }
        self.variable = variable
    }

    var rawValue: String { variable.rawValue }
    var weatherField: WeatherField { variable.weatherField }
}
