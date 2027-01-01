enum EcmwfEcdpsWamVariable: String, StringEnumHashable, CaseIterable, GenericVariable {
    case wave_direction
    case wave_height
    case wave_period
    case wave_peak_period
    

    
    var gribCode: String {
        switch self {
        case .wave_direction:
            return "mwd"
        case .wave_height:
            return "swh" // Significant height of combined wind waves and swell
        case .wave_period:
            return "mwp"
        case .wave_peak_period:
            return "pp1d"
        }
    }
    
    func multiplyAdd(dtSeconds: Int) -> (multiply: Float, add: Float)? {
        switch self {
        default:
            return nil
        }
    }
}
