import Foundation
import Testing
@testable import HomeAssistantCore

@Test func energyWidgetKeepsSelectionsWhileDisabled() throws {
    let oldConfiguration = try JSONDecoder().decode(AppConfiguration.self, from: Data("{}".utf8))
    #expect(!oldConfiguration.energyWidget.isEnabled)
    #expect(oldConfiguration.energyWidget.activeEntityIDs.isEmpty)

    var widget = oldConfiguration.energyWidget
    widget[.solar] = " sensor.solar_power "
    widget[.home] = "sensor.solar_power"
    widget[.battery] = "not an entity"
    #expect(widget[.solar] == "sensor.solar_power")
    #expect(widget[.battery] == nil)
    #expect(widget.activeEntityIDs.isEmpty)

    var configuration = oldConfiguration
    configuration.energyWidget = widget
    let restored = try JSONDecoder().decode(AppConfiguration.self, from: JSONEncoder().encode(configuration))
    #expect(restored == configuration)

    widget.isEnabled = true
    #expect(widget.activeEntityIDs == ["sensor.solar_power"])
    widget[.solar] = nil
    #expect(widget.activeEntityIDs == ["sensor.solar_power"])
    widget[.home] = nil
    #expect(widget.activeEntityIDs.isEmpty)
}

@Test func energyWidgetUsesInstantaneousPowerAndBatteryPercentage() {
    func reading(_ value: String, unit: String) -> EntityState {
        EntityState(
            entityID: "sensor.energy",
            state: value,
            attributes: ["unit_of_measurement": .string(unit)]
        )
    }

    #expect(EnergyMetric.solar.value(from: reading("2.5", unit: "kW")) == 2_500)
    #expect(EnergyMetric.solar.value(from: reading("500", unit: "mW")) == 0.5)
    #expect(EnergyMetric.home.value(from: reading("-200", unit: "W")) == -200)
    #expect(EnergyMetric.home.value(from: reading("0", unit: "W")) == 0)
    #expect(EnergyMetric.home.value(from: reading("1", unit: "kWh")) == nil)
    #expect(EnergyMetric.home.value(from: reading("unknown", unit: "W")) == nil)
    #expect(EnergyMetric.solar.value(from: reading("infinity", unit: "W")) == nil)
    #expect(EnergyMetric.battery.value(from: reading("80.5", unit: "%")) == 80.5)
    #expect(EnergyMetric.battery.value(from: reading("125", unit: "%")) == nil)
    #expect(EnergyMetric.battery.value(from: reading("10", unit: "kWh")) == nil)
    #expect(EnergyMetric.battery.value(from: reading("unavailable", unit: "%")) == nil)
}
