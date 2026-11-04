import Foundation
@testable import HomeAssistantCore
import Testing

@Suite("Home Assistant Core")
struct HomeAssistantCoreTests {
    @Test("Normalisation et ordre des adresses")
    func urlNormalizationAndCandidateOrder() throws {
        var configuration = AppConfiguration(
            localURL: " homeassistant.local:8123/ ",
            remoteURL: "https://example.ui.nabu.casa/",
            connectionMode: .automatic,
            allowInsecureLocalHTTP: true,
            trustedWiFiName: "Maison"
        )

        #expect(configuration.normalizedLocalURL?.absoluteString == "http://homeassistant.local:8123")
        #expect(configuration.normalizedRemoteURL?.absoluteString == "https://example.ui.nabu.casa")
        #expect(configuration.candidateURLs.compactMap(\.host) == ["homeassistant.local", "example.ui.nabu.casa"])

        configuration.connectionMode = .remoteOnly
        #expect(configuration.candidateURLs.compactMap(\.host) == ["example.ui.nabu.casa"])
    }

    @Test("Refus des adresses HTTP non approuvées")
    func insecureEndpointsAreNotUsedWithoutExplicitLocalOptIn() {
        let configuration = AppConfiguration(
            localURL: "http://homeassistant.local:8123",
            remoteURL: "http://ha.example.test",
            connectionMode: .automatic
        )

        #expect(configuration.candidateURLs.isEmpty)
        #expect(!configuration.isConfigured)
    }

    @Test("HTTP local limité aux hôtes locaux")
    func insecureLocalHTTPRejectsPublicHost() {
        let publicHost = AppConfiguration(
            localURL: "http://example.com",
            connectionMode: .localOnly,
            allowInsecureLocalHTTP: true,
            trustedWiFiName: "Maison"
        )
        let privateHost = AppConfiguration(
            localURL: "http://192.168.1.10:8123",
            connectionMode: .localOnly,
            allowInsecureLocalHTTP: true,
            trustedWiFiName: "Maison"
        )

        #expect(!publicHost.isConfigured)
        #expect(privateHost.isConfigured)

        var spoofedPrefix = publicHost
        spoofedPrefix.localURL = "http://fcevil.example"
        #expect(!spoofedPrefix.isConfigured)
        spoofedPrefix.localURL = "http://evil.192.168.1.2"
        #expect(!spoofedPrefix.isConfigured)
    }

    @Test("Migration des préférences antérieures")
    func configurationMigrationDefaultsNewSecuritySetting() throws {
        let legacy = #"{"localURL":"http://homeassistant.local:8123","remoteURL":"","connectionMode":"automatic","requestTimeout":5,"fallbackRefreshInterval":60,"showStateInMenuBar":false,"launchAtLogin":false}"#
        let decoded = try JSONDecoder().decode(AppConfiguration.self, from: Data(legacy.utf8))

        #expect(!decoded.allowInsecureLocalHTTP)
        #expect(!decoded.showStateInMenuBar)
        #expect(decoded.candidateURLs.isEmpty)
        #expect(decoded.stateUpdateMode == .stateChanges)
        #expect(decoded.stateUpdateInterval == 30)
    }

    @Test("La valeur de l’entité est visible par défaut dans la barre des menus")
    func menuBarStateDefaultsToVisible() throws {
        #expect(AppConfiguration().showStateInMenuBar)

        let legacyWithoutPreference = #"{"localURL":"https://ha.example.test"}"#
        let decoded = try JSONDecoder().decode(
            AppConfiguration.self,
            from: Data(legacyWithoutPreference.utf8)
        )
        #expect(decoded.showStateInMenuBar)
    }

    @Test("Conservation du chemin de proxy")
    func urlNormalizationPreservesProxyPath() {
        let url = AppConfiguration.normalizeURL("https://example.test/home-assistant/")
        #expect(url?.absoluteString == "https://example.test/home-assistant")
    }

    @Test("Décodage des dates Home Assistant")
    func entityDecodingAcceptsFractionalISO8601Dates() throws {
        let json = #"""
        {
          "entity_id": "sensor.salon",
          "state": "21.5",
          "attributes": {"friendly_name": "Salon", "unit_of_measurement": "°C"},
          "last_changed": "2026-08-12T12:34:56.123456+00:00",
          "last_updated": "2026-08-12T12:34:56.123456+00:00"
        }
        """#

        let state = try JSONDecoder.homeAssistant.decode(EntityState.self, from: Data(json.utf8))
        #expect(state.entityID == "sensor.salon")
        #expect(state.friendlyName == "Salon")
        #expect(EntityPresentation.formattedState(state) == "21.5 °C")
        #expect(state.lastUpdated != nil)
        #expect(EntityPresentation.formattedState(
            state,
            decimalPlaces: 2,
            locale: Locale(identifier: "fr_BE")
        ) == "21,50 °C")
    }

    @Test("États binaires adaptés à leur type")
    func binarySensorStatesUseDeviceClassSemantics() {
        let expectations: [(String?, String, String)] = [
            ("door", "Ouvert", "Fermé"),
            ("garage_door", "Ouvert", "Fermé"),
            ("opening", "Ouvert", "Fermé"),
            ("window", "Ouvert", "Fermé"),
            ("lock", "Déverrouillé", "Verrouillé"),
            ("motion", "Mouvement détecté", "Aucun mouvement"),
            ("occupancy", "Occupé", "Libre"),
            ("presence", "Présent", "Absent"),
            ("connectivity", "Connecté", "Déconnecté"),
            ("moisture", "Humide", "Sec"),
            ("smoke", "Fumée détectée", "Aucune fumée"),
            ("problem", "Problème détecté", "Aucun problème"),
            (nil, "Actif", "Inactif")
        ]

        for (deviceClass, activeLabel, inactiveLabel) in expectations {
            let attributes = deviceClass.map { ["device_class": JSONValue.string($0)] } ?? [:]
            let active = EntityState(
                entityID: "binary_sensor.test",
                state: "on",
                attributes: attributes
            )
            let inactive = EntityState(
                entityID: "binary_sensor.test",
                state: "off",
                attributes: attributes
            )
            #expect(EntityPresentation.formattedState(active) == activeLabel)
            #expect(EntityPresentation.formattedState(inactive) == inactiveLabel)
        }
    }

    @Test("Les états identiques gardent le sens de leur domaine")
    func rawStatesAreTranslatedByDomain() {
        let light = EntityState(entityID: "light.salon", state: "on")
        let update = EntityState(entityID: "update.ha", state: "on")
        let climate = EntityState(entityID: "climate.salon", state: "cool")
        let locking = EntityState(entityID: "lock.entree", state: "locking")
        let unavailableDoor = EntityState(
            entityID: "binary_sensor.porte",
            state: "unavailable",
            attributes: ["device_class": .string("door")]
        )

        #expect(EntityPresentation.formattedState(light) == "Allumé")
        #expect(EntityPresentation.formattedState(update) == "Mise à jour disponible")
        #expect(EntityPresentation.formattedState(climate) == "Climatisation")
        #expect(EntityPresentation.formattedState(locking) == "Verrouillage…")
        #expect(EntityPresentation.formattedState(unavailableDoor) == "Indisponible")
    }

    @Test("Décodage des capacités complètes d’une climatisation")
    func climateCapabilitiesAreTyped() {
        let state = EntityState(
            entityID: "climate.salon",
            state: "heat",
            attributes: [
                "current_temperature": .number(20.4),
                "temperature": .number(22),
                "min_temp": .number(7),
                "max_temp": .number(35),
                "target_temp_step": .number(0.5),
                "temperature_unit": .string("°C"),
                "current_humidity": .number(44),
                "humidity": .number(50),
                "min_humidity": .number(30),
                "max_humidity": .number(80),
                "target_humidity_step": .number(5),
                "hvac_action": .string("heating"),
                "hvac_modes": .array([.string("off"), .string("heat"), .string("cool")]),
                "preset_mode": .string("eco"),
                "preset_modes": .array([.string("none"), .string("eco")]),
                "fan_mode": .string("auto"),
                "fan_modes": .array([.string("auto"), .string("high")]),
                "swing_mode": .string("off"),
                "swing_modes": .array([.string("off"), .string("both")]),
                "swing_horizontal_mode": .string("off"),
                "swing_horizontal_modes": .array([.string("off"), .string("on")]),
                "supported_features": .number(957)
            ]
        )

        let climate = ClimateControlState(state)
        #expect(climate?.currentTemperature == 20.4)
        #expect(climate?.targetTemperature == 22)
        #expect(climate?.temperatureStep == 0.5)
        #expect(climate?.temperatureUnit == "°C")
        #expect(climate?.hvacModes == ["off", "heat", "cool"])
        #expect(climate?.supportsTargetTemperature == true)
        #expect(climate?.supportsTargetTemperatureRange == false)
        #expect(climate?.supportsTargetHumidity == true)
        #expect(climate?.supportsFanMode == true)
        #expect(climate?.supportsPresetMode == true)
        #expect(climate?.supportsSwingMode == true)
        #expect(climate?.supportsHorizontalSwingMode == true)
        #expect(climate?.supportsTurnOn == true)
        #expect(climate?.supportsTurnOff == true)
    }

    @Test("Services Home Assistant de climatisation")
    func climateServiceCallsMatchCapabilities() {
        let singleState = EntityState(
            entityID: "climate.salon",
            state: "heat",
            attributes: [
                "temperature": .number(22),
                "min_temp": .number(7),
                "max_temp": .number(35),
                "target_temp_step": .number(0.5),
                "hvac_modes": .array([.string("off"), .string("heat"), .string("cool")]),
                "preset_mode": .string("eco"),
                "preset_modes": .array([.string("eco"), .string("comfort")]),
                "fan_mode": .string("auto"),
                "fan_modes": .array([.string("auto"), .string("high")]),
                "swing_mode": .string("off"),
                "swing_modes": .array([.string("off"), .string("both")]),
                "swing_horizontal_mode": .string("off"),
                "swing_horizontal_modes": .array([.string("off"), .string("on")]),
                "humidity": .number(45),
                "min_humidity": .number(30),
                "max_humidity": .number(80),
                "target_humidity_step": .number(5),
                "supported_features": .number(957)
            ]
        )
        let climate = ClimateControlState(singleState)!

        #expect(climate.setHVACMode("cool")?.service == "set_hvac_mode")
        #expect(climate.setHVACMode("turbo") == nil)
        #expect(climate.setTargetTemperature(22.26)?.data["temperature"] == .number(22.5))
        #expect(climate.setTargetHumidity(47)?.data["humidity"] == .number(45))
        #expect(climate.setPresetMode("comfort")?.data["preset_mode"] == .string("comfort"))
        #expect(climate.setFanMode("high")?.service == "set_fan_mode")
        #expect(climate.setSwingMode("both")?.data["swing_mode"] == .string("both"))
        #expect(climate.setHorizontalSwingMode("on")?.service == "set_swing_horizontal_mode")
        #expect(climate.turnOn()?.service == "turn_on")
        #expect(climate.turnOff()?.service == "turn_off")
        #expect(climate.setTargetTemperature(22)?.data["entity_id"] == .string("climate.salon"))

        let rangeState = EntityState(
            entityID: "climate.chambre",
            state: "heat_cool",
            attributes: [
                "target_temp_low": .number(19),
                "target_temp_high": .number(24),
                "min_temp": .number(10),
                "max_temp": .number(30),
                "target_temp_step": .number(1),
                "supported_features": .number(2)
            ]
        )
        let rangedClimate = ClimateControlState(rangeState)!
        let rangeCall = rangedClimate.setTargetTemperatureRange(low: 18.6, high: 24.4)
        #expect(rangeCall?.service == "set_temperature")
        #expect(rangeCall?.data["target_temp_low"] == .number(19))
        #expect(rangeCall?.data["target_temp_high"] == .number(24))
        #expect(rangedClimate.setTargetTemperatureRange(low: 25, high: 20) == nil)
        #expect(rangedClimate.setTargetTemperature(22) == nil)
    }

    @Test("Une ancienne consigne ne confirme pas la baisse demandée")
    func climateTemperatureConfirmation() {
        let call = ServiceCall(domain: "climate", service: "set_temperature", data: [
            "entity_id": .string("climate.salon"),
            "target_temp_low": .number(18),
            "target_temp_high": .number(23)
        ])
        let stale = EntityState(entityID: "climate.salon", state: "heat_cool", attributes: [
            "target_temp_low": .number(18),
            "target_temp_high": .number(24)
        ])
        let confirmed = EntityState(entityID: "climate.salon", state: "heat_cool", attributes: [
            "target_temp_low": .number(18),
            "target_temp_high": .number(23)
        ])

        #expect(call.stateConfirmation(in: stale) == false)
        #expect(call.stateConfirmation(in: confirmed) == true)
    }

    @Test("La confirmation respecte la valeur et l’entité ciblées")
    func serviceCallStateConfirmation() {
        let light = EntityState(entityID: "light.salon", state: "on", attributes: [
            "brightness": .number(128)
        ])
        let brightness = ServiceCall(domain: "light", service: "turn_on", data: [
            "entity_id": .string(light.entityID), "brightness_pct": .number(50)
        ])
        #expect(brightness.stateConfirmation(in: light) == true)
        #expect(brightness.stateConfirmation(in: EntityState(entityID: light.entityID, state: "on")) == false)
        #expect(brightness.stateConfirmation(in: EntityState(entityID: "light.autre", state: "on")) == nil)

        let number = EntityState(entityID: "number.volume", state: "22.50")
        let setNumber = ServiceCall(domain: "number", service: "set_value", data: [
            "entity_id": .string(number.entityID), "value": .number(22.5)
        ])
        #expect(setNumber.stateConfirmation(in: number) == true)

        let button = EntityState(entityID: "button.reboot", state: "unknown")
        let press = ServiceCall(domain: "button", service: "press", entityID: button.entityID)
        #expect(press.stateConfirmation(in: button) == nil)
    }

    @Test("Marche et arrêt climat respectent les capacités annoncées")
    func genericClimateActionDoesNotInventUnsupportedServices() {
        let modeOnly = EntityState(
            entityID: "climate.salon",
            state: "heat",
            attributes: [
                "hvac_modes": .array([.string("off"), .string("heat")]),
                "supported_features": .number(0)
            ]
        )
        let shortcut = EntityShortcut(entityID: modeOnly.entityID, displayMode: .toggle)
        #expect(EntityPresentation.action(
            for: false,
            state: modeOnly,
            shortcut: shortcut
        )?.service == "set_hvac_mode")
        #expect(EntityPresentation.action(
            for: true,
            state: modeOnly,
            shortcut: shortcut
        ) == nil)

        let power = EntityState(
            entityID: "climate.chambre",
            state: "off",
            attributes: ["supported_features": .number(384)]
        )
        let powerShortcut = EntityShortcut(entityID: power.entityID, displayMode: .toggle)
        #expect(EntityPresentation.action(
            for: true,
            state: power,
            shortcut: powerShortcut
        )?.service == "turn_on")
        #expect(EntityPresentation.action(
            for: false,
            state: power,
            shortcut: powerShortcut
        )?.service == "turn_off")
    }

    @Test("Actions et icônes par domaine")
    func domainActionMapping() {
        let light = EntityState(entityID: "light.salon", state: "off")
        let shortcut = EntityShortcut(entityID: light.entityID)
        let action = EntityPresentation.action(for: true, state: light, shortcut: shortcut)

        #expect(action?.domain == "light")
        #expect(action?.service == "turn_on")
        #expect(action?.data["entity_id"] == .string("light.salon"))
        #expect(EntityPresentation.symbol(for: light) == "lightbulb")
    }

    @Test("Icônes monochromes contextuelles du menu")
    func contextualMenuSymbols() {
        let heating = EntityState(
            entityID: "climate.salon",
            state: "heat",
            attributes: ["hvac_action": .string("heating")]
        )
        let cooling = EntityState(
            entityID: "climate.chambre",
            state: "cool",
            attributes: ["hvac_action": .string("cooling")]
        )
        let stopped = EntityState(
            entityID: "climate.bureau",
            state: "off",
            attributes: ["hvac_action": .string("heating")]
        )
        let cold = EntityState(
            entityID: "sensor.exterieur",
            state: "62.6",
            attributes: [
                "device_class": .string("temperature"),
                "unit_of_measurement": .string("°F")
            ]
        )
        let hot = EntityState(
            entityID: "sensor.chambre",
            state: "26",
            attributes: [
                "device_class": .string("temperature"),
                "unit_of_measurement": .string("°C")
            ]
        )

        #expect(EntityPresentation.menuSymbol(for: heating) == "flame")
        #expect(EntityPresentation.menuSymbol(for: cooling) == "snowflake")
        #expect(EntityPresentation.menuSymbol(for: stopped) == "power")
        #expect(EntityPresentation.menuSymbol(for: cold) == "thermometer.low")
        #expect(EntityPresentation.menuSymbol(for: hot) == "thermometer.high")

        let custom = EntityShortcut(
            entityID: heating.entityID,
            customIcon: "house.fill",
            iconMode: .custom
        )
        #expect(EntityPresentation.menuSymbol(for: heating, shortcut: custom) == "house.fill")
    }

    @Test("Services spécifiques des serrures et volets")
    func lockAndCoverUseSpecificServices() {
        let lock = EntityState(entityID: "lock.entree", state: "locked")
        let cover = EntityState(
            entityID: "cover.garage",
            state: "closed",
            attributes: ["supported_features": .number(3)]
        )

        #expect(EntityPresentation.action(
            for: false,
            state: lock,
            shortcut: EntityShortcut(entityID: lock.entityID)
        )?.service == "unlock")
        #expect(EntityPresentation.action(
            for: true,
            state: cover,
            shortcut: EntityShortcut(entityID: cover.entityID)
        )?.service == "open_cover")
    }

    @Test("Sélecteurs Home Assistant détectés et commandés strictement")
    func selectControlsUseExactOptionsAndDomains() {
        let options: [JSONValue] = [
            .string("Maison"),
            .string("Mode nuit"),
            .string("Maison"),
            .string("eco_plus"),
            .string("Mode nuit")
        ]
        let inputSelect = EntityState(
            entityID: "input_select.profil",
            state: "Mode nuit",
            attributes: ["options": .array(options)]
        )
        let select = EntityState(
            entityID: "select.ventilation",
            state: "eco_plus",
            attributes: ["options": .array(options)]
        )

        #expect(EntityPresentation.controlKind(
            for: inputSelect,
            shortcut: EntityShortcut(entityID: inputSelect.entityID)
        ) == .selection(options: ["Maison", "Mode nuit", "eco_plus"]))
        #expect(EntityPresentation.formattedState(inputSelect) == "Mode nuit")

        let inputCall = EntityPresentation.selectionAction(option: "Mode nuit", state: inputSelect)
        #expect(inputCall?.domain == "input_select")
        #expect(inputCall?.service == "select_option")
        #expect(inputCall?.data["entity_id"] == .string(inputSelect.entityID))
        #expect(inputCall?.data["option"] == .string("Mode nuit"))

        let selectCall = EntityPresentation.selectionAction(option: "eco_plus", state: select)
        #expect(selectCall?.domain == "select")
        #expect(selectCall?.service == "select_option")
        #expect(EntityPresentation.selectionAction(option: "Eco_plus", state: select) == nil)
        #expect(EntityPresentation.selectionAction(option: "absent", state: inputSelect) == nil)
    }

    @Test("Options absentes ou malformées restent en lecture seule")
    func malformedSelectionsStayReadOnly() {
        let empty = EntityState(
            entityID: "input_select.vide",
            state: "unknown",
            attributes: ["options": .array([])]
        )
        let malformed = EntityState(
            entityID: "select.invalide",
            state: "Un",
            attributes: ["options": .array([.string("Un"), .number(2)])]
        )
        let sensor = EntityState(
            entityID: "sensor.profil",
            state: "Un",
            attributes: ["options": .array([.string("Un"), .string("Deux")])]
        )

        #expect(EntityPresentation.controlKind(
            for: empty,
            shortcut: EntityShortcut(entityID: empty.entityID)
        ) == .status)
        #expect(EntityPresentation.controlKind(
            for: malformed,
            shortcut: EntityShortcut(entityID: malformed.entityID)
        ) == .status)
        #expect(EntityPresentation.controlKind(
            for: sensor,
            shortcut: EntityShortcut(entityID: sensor.entityID)
        ) == .status)
    }

    @Test("Modes de contrôle filtrés selon les capacités")
    func displayModesMatchEntityCapabilities() {
        let light = EntityState(entityID: "light.salon", state: "off")
        let button = EntityState(entityID: "button.sonner", state: "unknown")
        let select = EntityState(
            entityID: "select.mode",
            state: "Auto",
            attributes: ["options": .array([.string("Auto"), .string("Manuel")])]
        )
        let mediaWithoutPower = EntityState(
            entityID: "media_player.radio",
            state: "idle",
            attributes: ["supported_features": .number(1)]
        )
        let mediaWithPower = EntityState(
            entityID: "media_player.tv",
            state: "off",
            attributes: ["supported_features": .number(384)]
        )
        let custom = EntityShortcut(
            entityID: "sensor.action",
            serviceDomain: "script",
            serviceName: "turn_on"
        )

        #expect(EntityPresentation.supportedDisplayModes(
            for: light,
            shortcut: EntityShortcut(entityID: light.entityID)
        ) == [.automatic, .toggle, .statusOnly])
        #expect(EntityPresentation.supportedDisplayModes(
            for: button,
            shortcut: EntityShortcut(entityID: button.entityID)
        ) == [.automatic, .button, .statusOnly])
        #expect(EntityPresentation.supportedDisplayModes(
            for: select,
            shortcut: EntityShortcut(entityID: select.entityID)
        ) == [.automatic, .statusOnly])
        #expect(EntityPresentation.supportedDisplayModes(
            for: mediaWithoutPower,
            shortcut: EntityShortcut(entityID: mediaWithoutPower.entityID)
        ) == [.automatic, .statusOnly])
        #expect(EntityPresentation.supportedDisplayModes(
            for: mediaWithPower,
            shortcut: EntityShortcut(entityID: mediaWithPower.entityID)
        ) == [.automatic, .toggle, .statusOnly])
        #expect(EntityPresentation.supportedDisplayModes(for: nil, shortcut: custom)
                == [.automatic, .button, .statusOnly])
    }

    @Test("Les sirènes exigent les deux capacités d’alimentation")
    func sirenControlsRequireAdvertisedPowerCapabilities() {
        let incomplete = EntityState(
            entityID: "siren.alarme",
            state: "off",
            attributes: ["supported_features": .number(1)]
        )
        let complete = EntityState(
            entityID: "siren.alarme",
            state: "off",
            attributes: ["supported_features": .number(3)]
        )

        #expect(EntityPresentation.controlKind(
            for: incomplete,
            shortcut: EntityShortcut(entityID: incomplete.entityID)
        ) == .status)
        #expect(EntityPresentation.action(
            for: true,
            state: incomplete,
            shortcut: EntityShortcut(entityID: incomplete.entityID)
        ) == nil)
        #expect(EntityPresentation.controlKind(
            for: complete,
            shortcut: EntityShortcut(entityID: complete.entityID)
        ) == .toggle)
        #expect(EntityPresentation.action(
            for: true,
            state: complete,
            shortcut: EntityShortcut(entityID: complete.entityID)
        )?.service == "turn_on")
    }

    @Test("Modes historiques incompatibles ne fabriquent aucune action")
    func incompatibleLegacyModesAreNeutralized() {
        let sensor = EntityState(entityID: "sensor.temperature", state: "21")
        for mode in [ShortcutDisplayMode.toggle, .button] {
            let shortcut = EntityShortcut(entityID: sensor.entityID, displayMode: mode)
            #expect(EntityPresentation.controlKind(for: sensor, shortcut: shortcut) == .status)
            #expect(EntityPresentation.action(for: true, state: sensor, shortcut: shortcut) == nil)
        }

        let customStatus = EntityShortcut(
            entityID: sensor.entityID,
            displayMode: .statusOnly,
            serviceDomain: "script",
            serviceName: "turn_on"
        )
        #expect(EntityPresentation.controlKind(for: sensor, shortcut: customStatus) == .status)
        #expect(EntityPresentation.action(for: nil, state: sensor, shortcut: customStatus) == nil)
    }

    @Test("Nombres et textes utilisent leurs services natifs")
    func numberAndTextControlsValidateValues() {
        let number = EntityState(
            entityID: "input_number.consigne",
            state: "20",
            attributes: [
                "min": .number(-20),
                "max": .number(35),
                "step": .number(0.5),
                "unit_of_measurement": .string("°C")
            ]
        )
        #expect(EntityPresentation.controlKind(
            for: number,
            shortcut: EntityShortcut(entityID: number.entityID)
        ) == .number(EntityNumberControl(minimum: -20, maximum: 35, step: 0.5)))
        #expect(EntityPresentation.numberAction(value: 21.26, state: number)?.data["value"] == .number(21.5))
        #expect(EntityPresentation.numberAction(value: 80, state: number)?.data["value"] == .number(35))
        #expect(EntityPresentation.numberAction(value: .infinity, state: number) == nil)

        let narrowNumber = EntityState(
            entityID: "number.ratio",
            state: "0.2",
            attributes: ["min": .number(0), "max": .number(0.5)]
        )
        #expect(EntityPresentation.controlKind(
            for: narrowNumber,
            shortcut: EntityShortcut(entityID: narrowNumber.entityID)
        ) == .number(EntityNumberControl(minimum: 0, maximum: 0.5, step: 0.1)))

        let text = EntityState(
            entityID: "input_text.message",
            state: "Bonjour",
            attributes: ["min": .number(2), "max": .number(8)]
        )
        #expect(EntityPresentation.textAction(value: "Salut", state: text)?.service == "set_value")
        #expect(EntityPresentation.textAction(value: "X", state: text) == nil)
        #expect(EntityPresentation.textAction(value: "Beaucoup trop long", state: text) == nil)

        let patternedText = EntityState(
            entityID: "text.pin",
            state: "1234",
            attributes: [
                "min": .number(4),
                "max": .number(4),
                "pattern": .string("^\\d{4}$")
            ]
        )
        #expect(EntityPresentation.controlKind(
            for: patternedText,
            shortcut: EntityShortcut(entityID: patternedText.entityID)
        ) == .text(EntityTextControl(
            minimumLength: 4,
            maximumLength: 4,
            isSecure: false,
            pattern: "^\\d{4}$"
        )))
        #expect(EntityPresentation.textAction(value: "2048", state: patternedText)?.service == "set_value")
        #expect(EntityPresentation.textAction(value: "abcd", state: patternedText) == nil)

        let prefixPattern = EntityState(
            entityID: "text.prefixe",
            state: "12abc",
            attributes: ["pattern": .string("\\d{2}")]
        )
        #expect(EntityPresentation.textAction(value: "12abc", state: prefixPattern) != nil)
        #expect(EntityPresentation.textAction(value: "x12", state: prefixPattern) == nil)

        let scalarLimitedText = EntityState(
            entityID: "text.court",
            state: "ok",
            attributes: ["min": .number(0), "max": .number(2)]
        )
        #expect(EntityPresentation.textAction(value: "é", state: scalarLimitedText) != nil)
        #expect(EntityPresentation.textAction(value: "👨‍👩‍👧‍👦", state: scalarLimitedText) == nil)

        let secret = EntityState(
            entityID: "input_text.code",
            state: "1234",
            attributes: ["mode": .string("password")]
        )
        #expect(EntityPresentation.formattedState(secret) == "Valeur masquée")
    }

    @Test("Dates et heures utilisent le contrôle et le format de leur domaine")
    func dateAndTimeControlsUseNativeFormats() {
        let value = Date(timeIntervalSince1970: 1_730_445_300) // 2024-11-01 07:15:00 UTC
        let utc = TimeZone(secondsFromGMT: 0)!
        let date = EntityState(entityID: "date.entretien", state: "2024-10-01")
        let time = EntityState(entityID: "time.reveil", state: "06:30:00")
        let dateTime = EntityState(entityID: "datetime.depart", state: "2024-10-01T06:30:00Z")
        let inputDateTime = EntityState(
            entityID: "input_datetime.rappel",
            state: "2024-10-01 06:30:00",
            attributes: ["has_date": .bool(true), "has_time": .bool(true)]
        )

        #expect(EntityPresentation.controlKind(
            for: date,
            shortcut: EntityShortcut(entityID: date.entityID)
        ) == .dateTime(EntityDateTimeControl(hasDate: true, hasTime: false)))
        #expect(EntityPresentation.dateTimeAction(
            value: value,
            state: date,
            timeZone: utc
        )?.data["date"] == .string("2024-11-01"))
        #expect(EntityPresentation.dateTimeAction(
            value: value,
            state: time,
            timeZone: utc
        )?.data["time"] == .string("07:15:00"))
        #expect(EntityPresentation.dateTimeAction(
            value: value,
            state: dateTime,
            timeZone: utc
        )?.data["datetime"] == .string("2024-11-01T07:15:00Z"))

        let inputCall = EntityPresentation.dateTimeAction(
            value: value,
            state: inputDateTime,
            timeZone: utc
        )
        #expect(inputCall?.service == "set_datetime")
        #expect(inputCall?.data["datetime"] == .string("2024-11-01 07:15:00"))

        let invalid = EntityState(entityID: "input_datetime.invalide", state: "unknown")
        #expect(EntityPresentation.controlKind(
            for: invalid,
            shortcut: EntityShortcut(entityID: invalid.entityID)
        ) == .status)
        #expect(EntityPresentation.dateTimeAction(value: value, state: invalid, timeZone: utc) == nil)
    }

    @Test("Commandes composées respectent les capacités annoncées")
    func compoundControlsRespectCapabilities() {
        let openOnly = EntityState(
            entityID: "cover.portail",
            state: "closed",
            attributes: ["supported_features": .number(1)]
        )
        #expect(EntityPresentation.controlKind(
            for: openOnly,
            shortcut: EntityShortcut(entityID: openOnly.entityID)
        ) == .openClose(
            canOpen: true,
            canClose: false,
            canStop: false,
            canSetPosition: false
        ))
        #expect(EntityPresentation.action(
            for: true,
            state: openOnly,
            shortcut: EntityShortcut(entityID: openOnly.entityID)
        )?.service == "open_cover")
        #expect(EntityPresentation.action(
            for: false,
            state: openOnly,
            shortcut: EntityShortcut(entityID: openOnly.entityID)
        ) == nil)

        let positionOnlyValve = EntityState(
            entityID: "valve.arrivee",
            state: "closed",
            attributes: ["supported_features": .number(4)]
        )
        #expect(EntityPresentation.controlKind(
            for: positionOnlyValve,
            shortcut: EntityShortcut(entityID: positionOnlyValve.entityID)
        ) == .openClose(
            canOpen: false,
            canClose: false,
            canStop: false,
            canSetPosition: true
        ))
        #expect(EntityPresentation.action(
            for: true,
            state: positionOnlyValve,
            shortcut: EntityShortcut(entityID: positionOnlyValve.entityID)
        ) == nil)
        let positionCall = EntityPresentation.openClosePositionAction(
            position: 42.6,
            state: positionOnlyValve
        )
        #expect(positionCall?.domain == "valve")
        #expect(positionCall?.service == "set_valve_position")
        #expect(positionCall?.data["position"] == .number(43))
        #expect(EntityPresentation.openClosePositionAction(
            position: .infinity,
            state: positionOnlyValve
        ) == nil)

        let stoppableCover = EntityState(
            entityID: "cover.store",
            state: "opening",
            attributes: ["supported_features": .number(15)]
        )
        #expect(EntityPresentation.controlKind(
            for: stoppableCover,
            shortcut: EntityShortcut(entityID: stoppableCover.entityID)
        ) == .openClose(
            canOpen: true,
            canClose: true,
            canStop: true,
            canSetPosition: true
        ))
        #expect(EntityPresentation.openCloseStopAction(state: stoppableCover)?.service == "stop_cover")
        #expect(EntityPresentation.openClosePositionAction(
            position: 120,
            state: stoppableCover
        )?.data["position"] == .number(100))

        let fakeGarageDomain = EntityState(
            entityID: "garage_door.portail",
            state: "closed",
            attributes: ["supported_features": .number(3)]
        )
        #expect(EntityPresentation.controlKind(
            for: fakeGarageDomain,
            shortcut: EntityShortcut(entityID: fakeGarageDomain.entityID)
        ) == .status)
        #expect(EntityPresentation.action(
            for: true,
            state: fakeGarageDomain,
            shortcut: EntityShortcut(entityID: fakeGarageDomain.entityID)
        ) == nil)

        let codedLock = EntityState(
            entityID: "lock.entree",
            state: "locked",
            attributes: ["code_format": .string("^\\d{4}$")]
        )
        #expect(EntityPresentation.controlKind(
            for: codedLock,
            shortcut: EntityShortcut(entityID: codedLock.entityID)
        ) == .status)
        #expect(EntityPresentation.action(
            for: false,
            state: codedLock,
            shortcut: EntityShortcut(entityID: codedLock.entityID)
        ) == nil)

        let counter = EntityState(entityID: "counter.passages", state: "4")
        let decrementCall = EntityPresentation.counterAction(.decrement, state: counter)
        #expect(decrementCall?.domain == "counter")
        #expect(decrementCall?.service == "decrement")
        #expect(decrementCall?.data["entity_id"] == .string(counter.entityID))
        #expect(EntityPresentation.counterAction(.increment, state: counter)?.service == "increment")
        #expect(EntityPresentation.counterAction(.reset, state: counter)?.domain == "counter")

        let timer = EntityState(entityID: "timer.cuisson", state: "active")
        #expect(EntityPresentation.timerAction(.pause, state: timer)?.service == "pause")
        #expect(EntityPresentation.timerAction(.cancel, state: timer)?.domain == "timer")
    }

    @Test("Les anciens groupes ne sont commandés que pour les états on/off")
    func oldStyleGroupsRequireBinaryStatesForToggle() {
        let binaryGroup = EntityState(entityID: "group.lumieres", state: "off")
        let nonBinaryGroup = EntityState(entityID: "group.presences", state: "home")

        #expect(EntityPresentation.controlKind(
            for: binaryGroup,
            shortcut: EntityShortcut(entityID: binaryGroup.entityID)
        ) == .toggle)
        let turnOn = EntityPresentation.action(
            for: true,
            state: binaryGroup,
            shortcut: EntityShortcut(entityID: binaryGroup.entityID)
        )
        #expect(turnOn?.domain == "homeassistant")
        #expect(turnOn?.service == "turn_on")

        #expect(EntityPresentation.controlKind(
            for: nonBinaryGroup,
            shortcut: EntityShortcut(entityID: nonBinaryGroup.entityID)
        ) == .status)
        #expect(EntityPresentation.action(
            for: true,
            state: nonBinaryGroup,
            shortcut: EntityShortcut(entityID: nonBinaryGroup.entityID)
        ) == nil)
        #expect(EntityPresentation.supportedDisplayModes(
            for: nil,
            shortcut: EntityShortcut(entityID: "group.inconnu")
        ) == [.automatic, .statusOnly])
    }

    @Test("Ajout automatique de entity_id aux actions personnalisées")
    func customServiceAddsEntityID() {
        let state = EntityState(entityID: "remote.portail", state: "on")
        let shortcut = EntityShortcut(
            entityID: state.entityID,
            displayMode: .button,
            serviceDomain: "remote",
            serviceName: "send_command",
            serviceData: ["command": .string("open")]
        )

        let action = EntityPresentation.action(for: nil, state: state, shortcut: shortcut)
        #expect(action?.domain == "remote")
        #expect(action?.service == "send_command")
        #expect(action?.data["entity_id"] == .string(state.entityID))
        #expect(action?.data["command"] == .string("open"))
    }

    @Test("Validation des identifiants d’entités")
    func validatesEntityIDs() {
        #expect(EntityShortcut.isValidEntityID("light.salon"))
        #expect(EntityShortcut.isValidEntityID("sensor.temperature_1"))
        #expect(!EntityShortcut.isValidEntityID("."))
        #expect(!EntityShortcut.isValidEntityID("light."))
        #expect(!EntityShortcut.isValidEntityID("Light.Salon"))
        #expect(!EntityShortcut.isValidEntityID("light.salon.zone"))
        #expect(EntityShortcut.isValidEntityID("sensor.3d_printer"))
        #expect(!EntityShortcut.isValidEntityID("_sensor.foo"))
        #expect(!EntityShortcut.isValidEntityID("sensor.foo_"))
        #expect(!EntityShortcut.isValidEntityID("binary__sensor.motion"))
    }

    @Test("Migration et personnalisation d’un raccourci")
    func shortcutPresentationPreferencesRoundTrip() throws {
        let legacy = #"{"id":"00000000-0000-0000-0000-000000000001","entityID":"sensor.salon","customName":"","customIcon":"thermometer.medium","tint":"automatic","displayMode":"automatic","serviceDomain":"","serviceName":"","serviceData":{}}"#
        let migrated = try JSONDecoder().decode(EntityShortcut.self, from: Data(legacy.utf8))
        #expect(migrated.iconMode == .custom)
        #expect(migrated.decimalPlaces == nil)

        let customized = EntityShortcut(
            entityID: "sensor.salon",
            iconMode: .none,
            decimalPlaces: 3
        )
        let roundTrip = try JSONDecoder().decode(
            EntityShortcut.self,
            from: JSONEncoder().encode(customized)
        )
        #expect(roundTrip.iconMode == .none)
        #expect(!roundTrip.showsIcon)
        #expect(roundTrip.decimalPlaces == 3)
    }

    @Test("Bornage de l’intervalle d’actualisation")
    func updateIntervalIsClamped() {
        let short = AppConfiguration(stateUpdateMode: .periodic, stateUpdateInterval: 1)
        let long = AppConfiguration(stateUpdateMode: .periodic, stateUpdateInterval: 100_000)
        let aggressiveFallback = AppConfiguration(fallbackRefreshInterval: 0)
        let excessiveFallback = AppConfiguration(fallbackRefreshInterval: 100_000)
        #expect(short.stateUpdateInterval == 5)
        #expect(long.stateUpdateInterval == 3_600)
        #expect(aggressiveFallback.fallbackRefreshInterval == 30)
        #expect(excessiveFallback.fallbackRefreshInterval == 3_600)
    }

    @Test("Le tampon WebSocket s’adapte sans croissance excessive")
    func websocketEventBufferIsAdaptiveAndBounded() {
        #expect(HomeAssistantWebSocket.eventBufferCapacity(forEntityCount: -1) == 16)
        #expect(HomeAssistantWebSocket.eventBufferCapacity(forEntityCount: 0) == 16)
        #expect(HomeAssistantWebSocket.eventBufferCapacity(forEntityCount: 1) == 16)
        #expect(HomeAssistantWebSocket.eventBufferCapacity(forEntityCount: 12) == 24)
        #expect(HomeAssistantWebSocket.eventBufferCapacity(forEntityCount: 64) == 128)
        #expect(HomeAssistantWebSocket.eventBufferCapacity(forEntityCount: 10_000) == 128)
    }

    @Test("Une rafale WebSocket demande une resynchronisation si le tampon déborde")
    func websocketOverflowRequestsResynchronization() async {
        let (stream, continuation) = AsyncThrowingStream<HomeAssistantStreamEvent, Error>.makeStream(
            bufferingPolicy: .bufferingNewest(2)
        )
        var sequence: UInt64 = 0
        for index in 0..<5 {
            HomeAssistantWebSocket.yieldStateEvent(
                .stateChanged(EntityState(entityID: "sensor.\(index)", state: "on")),
                to: continuation,
                overflowSequence: &sequence
            )
        }
        continuation.finish()

        var receivedResync = false
        var lastMarker: UInt64 = 0
        var eventCount = 0
        do {
            for try await event in stream {
                eventCount += 1
                if case .resyncRequired(let marker) = event {
                    receivedResync = true
                    lastMarker = marker
                }
            }
        } catch {
            Issue.record("Unexpected stream error: \(error)")
        }
        #expect(eventCount == 2)
        #expect(receivedResync)
        #expect(lastMarker == sequence)
    }

    @Test("Un événement WebSocket sans débordement ne provoque pas de resynchronisation")
    func websocketEventWithoutOverflowDoesNotRequestResynchronization() async throws {
        let (stream, continuation) = AsyncThrowingStream<HomeAssistantStreamEvent, Error>.makeStream(
            bufferingPolicy: .bufferingNewest(2)
        )
        var sequence: UInt64 = 0
        HomeAssistantWebSocket.yieldStateEvent(
            .stateRemoved("sensor.test"), to: continuation, overflowSequence: &sequence
        )
        continuation.finish()

        var iterator = stream.makeAsyncIterator()
        let first = try await iterator.next()
        if case .stateRemoved(let id) = first {
            #expect(id == "sensor.test")
        } else {
            Issue.record("Expected the state removal event")
        }
        let second = try await iterator.next()
        if let second { Issue.record("Unexpected extra event: \(second)") }
        #expect(sequence == 0)
    }

    @Test("Les réglages généraux ne salissent pas le formulaire de connexion")
    func connectionSettingsComparisonIgnoresApplicationPreferences() {
        let connectionDraft = AppConfiguration(
            localURL: "https://ha.local",
            remoteURL: "https://ha.example.test",
            connectionMode: .automatic,
            requestTimeout: 10,
            showStateInMenuBar: false,
            launchAtLogin: false
        )
        var changedGeneralSettings = connectionDraft
        changedGeneralSettings.showStateInMenuBar = true
        changedGeneralSettings.launchAtLogin = true
        changedGeneralSettings.stateUpdateMode = .periodic
        changedGeneralSettings.stateUpdateInterval = 15

        #expect(connectionDraft.hasSameConnectionSettings(as: changedGeneralSettings))

        var changedConnection = changedGeneralSettings
        changedConnection.remoteURL = "https://other.example.test"
        #expect(!connectionDraft.hasSameConnectionSettings(as: changedConnection))
    }

    @Test("Le heartbeat ne termine sa continuation qu’une fois")
    func pingCompletionIsIdempotent() async throws {
        let completion = OneShotPingCompletion()

        try await withCheckedThrowingContinuation { continuation in
            completion.install(continuation)
            completion.finish(.success(()))
            completion.finish(.failure(HomeAssistantError.websocket("rappel tardif")))
        }
    }

    @Test("Le heartbeat tolère les courses entre réponse, délai et annulation")
    func pingCompletionHandlesConcurrentRaces() async {
        for _ in 0..<200 {
            let completion = OneShotPingCompletion()

            await withTaskGroup(of: Void.self) { group in
                group.addTask { completion.finish(.success(())) }
                group.addTask {
                    completion.finish(.failure(HomeAssistantError.websocket("délai")))
                }
                group.addTask { completion.finish(.failure(CancellationError())) }
            }

            do {
                try await withCheckedThrowingContinuation { continuation in
                    completion.install(continuation)
                }
            } catch {
                // Any contender may win; the invariant is exactly one resume.
            }
        }
    }
}
