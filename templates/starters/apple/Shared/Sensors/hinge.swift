extension Sensor {
    /// {{SENSOR_READS}}
    static let hinge = Sensor(id: "hinge", name: "{{SENSOR_NAME}}", symbol: "{{SENSOR_SYMBOL}}", purpose: "{{SENSOR_PURPOSE}}") {
        // No call says whether a device folds. An iPhone that does not fold never sends a hinge
        // change, so its switch turns on and nothing arrives.
        #if os(iOS)
        if #available(iOS 27.1, *) { true } else { false }
        #else
        false
        #endif
    }
}
