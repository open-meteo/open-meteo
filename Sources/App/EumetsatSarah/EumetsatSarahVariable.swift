enum EumetsatSarahVariable: String, StringEnumHashable, CaseIterable, GenericVariable, GenericVariableMixable {
    case shortwave_radiation
    case direct_radiation

    var eumetsatName: String {
        switch self {
        case .shortwave_radiation:
            return "SIS"
        case .direct_radiation:
            return "SID"
        }
    }

    var eumetsatApiName: String {
        switch self {
        case .shortwave_radiation:
            return "SISin"
        case .direct_radiation:
            return "SIDin"
        }
    }
}
