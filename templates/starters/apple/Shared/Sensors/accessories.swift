extension Sensor {
    /// {{SENSOR_READS}}
    static let accessories = Sensor(id: "accessories", name: "{{SENSOR_NAME}}", symbol: "{{SENSOR_SYMBOL}}", purpose: "{{SENSOR_PURPOSE}}") {
        // Every device this app runs on has Bluetooth. Asking the Bluetooth manager would show the
        // permission prompt, which waits until the person turns this on.
        true
    }
}
