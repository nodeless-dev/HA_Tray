import Foundation

extension ServiceCall {
    /// Returns nil when the command has no comparable state on this entity.
    public func stateConfirmation(in state: EntityState) -> Bool? {
        guard state.domain == domain, data["entity_id"] == .string(state.entityID) else { return nil }

        func matches(_ requested: JSONValue, _ reported: JSONValue?, tolerance: Double = 0.001) -> Bool {
            if case .number(let target) = requested {
                guard let actual = reported?.doubleValue else { return false }
                return abs(target - actual) < tolerance
            }
            return requested == reported
        }

        switch (domain, service) {
        case ("climate", "set_temperature"):
            let fields = ["temperature", "target_temp_low", "target_temp_high"]
            let targets = data.filter { fields.contains($0.key) }
            guard !targets.isEmpty else { return nil }
            return targets.allSatisfy { matches($0.value, state.attributes[$0.key]) }
        case ("climate", "set_humidity"):
            return data["humidity"].map { matches($0, state.attributes["humidity"]) }
        case ("climate", "set_hvac_mode"):
            return data["hvac_mode"].map { $0 == .string(state.state) }
        case ("climate", "set_preset_mode"), ("climate", "set_fan_mode"),
             ("climate", "set_swing_mode"), ("climate", "set_swing_horizontal_mode"):
            let attribute = String(service.dropFirst(4))
            return data[attribute].map { $0 == state.attributes[attribute] }
        case ("light", "turn_on"):
            let light = LightControlState(state)
            var confirmed = state.state == "on"
            if let target = data["brightness_pct"] {
                confirmed = confirmed && matches(target, light?.brightnessPercent.map(JSONValue.number), tolerance: 0.5)
            }
            if let target = data["color_temp_kelvin"] {
                confirmed = confirmed && matches(target, light?.colorTemperatureKelvin.map(JSONValue.number), tolerance: 10)
            }
            if let target = data["rgb_color"]?.arrayValue {
                guard let actual = state.attributes["rgb_color"]?.arrayValue else { return false }
                confirmed = confirmed && target.count == actual.count
                    && zip(target, actual).allSatisfy { matches($0.0, $0.1, tolerance: 4) }
            }
            return confirmed
        case ("climate", "turn_on"):
            return state.isOn
        case ("climate", "turn_off"):
            return state.state == "off"
        case ("light", "turn_off"):
            return state.state == "off"
        case (let domain, let service)
            where ["switch", "input_boolean", "automation", "remote", "humidifier", "fan", "siren"].contains(domain)
                && ["turn_on", "turn_off"].contains(service):
            return state.state == (service == "turn_on" ? "on" : "off")
        case ("select", "select_option"), ("input_select", "select_option"):
            return data["option"].map { $0 == .string(state.state) }
        case ("number", "set_value"), ("input_number", "set_value"),
             ("text", "set_value"), ("input_text", "set_value"):
            return data["value"].map { matches($0, .string(state.state)) }
        case ("date", "set_value"), ("time", "set_value"), ("input_datetime", "set_datetime"):
            return (data["datetime"] ?? data["date"] ?? data["time"]).map { $0 == .string(state.state) }
        case ("datetime", "set_value"):
            guard let value = data["datetime"]?.stringValue,
                  let target = try? Date.ISO8601FormatStyle().parse(value) else { return nil }
            let actual = (try? Date.ISO8601FormatStyle().parse(state.state))
                ?? (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(state.state))
            return actual == target
        default:
            return nil
        }
    }
}
