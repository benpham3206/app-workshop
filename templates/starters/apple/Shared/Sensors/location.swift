extension Sensor {
    /// {{SENSOR_READS}}
    static let location = Sensor(id: "location", name: "{{SENSOR_NAME}}", symbol: "{{SENSOR_SYMBOL}}", purpose: "{{SENSOR_PURPOSE}}") {
        // Every device this app runs on can find where it is. Location Services being off is the
        // permission path's job, not this one's.
        true
    }
}
