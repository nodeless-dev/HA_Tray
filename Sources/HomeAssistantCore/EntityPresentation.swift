import Foundation

public struct EntityNumberControl: Equatable, Sendable {
    public let minimum: Double
    public let maximum: Double
    public let step: Double

    public init(minimum: Double, maximum: Double, step: Double) {
        self.minimum = minimum
        self.maximum = maximum
        self.step = step
    }
}

public struct EntityTextControl: Equatable, Sendable {
    public let minimumLength: Int
    public let maximumLength: Int
    public let isSecure: Bool
    public let pattern: String?

    public init(
        minimumLength: Int,
        maximumLength: Int,
        isSecure: Bool,
        pattern: String? = nil
    ) {
        self.minimumLength = minimumLength
        self.maximumLength = maximumLength
        self.isSecure = isSecure
        self.pattern = pattern
    }
}

public struct EntityDateTimeControl: Equatable, Sendable {
    public let hasDate: Bool
    public let hasTime: Bool

    public init(hasDate: Bool, hasTime: Bool) {
        self.hasDate = hasDate
        self.hasTime = hasTime
    }
}

public enum CounterCommand: String, Equatable, Sendable {
    case decrement
    case increment
    case reset
}

public enum TimerCommand: String, Equatable, Sendable {
    case start
    case pause
    case cancel
}

public enum EntityControlKind: Equatable, Sendable {
    case toggle
    case light(LightControlState)
    case momentary(label: String)
    case openClose(
        canOpen: Bool,
        canClose: Bool,
        canStop: Bool,
        canSetPosition: Bool
    )
    case lockUnlock
    case climate
    case selection(options: [String])
    case number(EntityNumberControl)
    case text(EntityTextControl)
    case dateTime(EntityDateTimeControl)
    case counter
    case timer
    case status

    public var title: String {
        switch self {
        case .toggle: "Interrupteur"
        case .light: "Éclairage"
        case .momentary: "Bouton d’action"
        case .openClose: "Ouverture et fermeture"
        case .lockUnlock: "Verrouillage"
        case .climate: "Climatisation complète"
        case .selection: "Sélecteur"
        case .number: "Valeur réglable"
        case .text: "Champ de texte"
        case .dateTime(let control):
            if control.hasDate && control.hasTime { "Date et heure" }
            else if control.hasDate { "Date" }
            else { "Heure" }
        case .counter: "Compteur"
        case .timer: "Minuteur"
        case .status: "État uniquement"
        }
    }
}

public enum EntityPresentation {
    /// Returns the battery percentage exposed directly by an entity. Home
    /// Assistant integrations historically used a few attribute spellings, so
    /// accept the common numeric variants while keeping the UI scale uniform.
    public static func batteryLevel(for state: EntityState?) -> Double? {
        guard let state else { return nil }

        let attributeKeys = [
            "battery_level",
            "battery_percentage",
            "battery_percent",
        ]
        let rawValue = attributeKeys.lazy.compactMap { state.attributes[$0]?.doubleValue }.first
            ?? (state.deviceClass == "battery" ? Double(state.state) : nil)

        guard let rawValue, rawValue.isFinite else { return nil }
        return min(max(rawValue, 0), 100)
    }

    public static func controlKind(for state: EntityState?, shortcut: EntityShortcut) -> EntityControlKind {
        if shortcut.displayMode == .statusOnly { return .status }

        if shortcut.hasCustomService {
            return .momentary(label: "Exécuter")
        }

        guard let state else { return .status }

        let automaticKind = automaticControlKind(for: state)
        switch shortcut.displayMode {
        case .automatic:
            return automaticKind
        case .toggle:
            return supportsToggle(state) ? .toggle : automaticKind
        case .button:
            return automaticKind
        case .statusOnly:
            return .status
        }
    }

    public static func supportedDisplayModes(
        for state: EntityState?,
        shortcut: EntityShortcut
    ) -> [ShortcutDisplayMode] {
        if shortcut.hasCustomService {
            return [.automatic, .button, .statusOnly]
        }

        let domain = state?.domain ?? domain(from: shortcut.entityID)
        if let state, supportsToggle(state) {
            return [.automatic, .toggle, .statusOnly]
        }
        if state == nil, alwaysToggleDomains.contains(domain) {
            return [.automatic, .toggle, .statusOnly]
        }
        if momentaryDomains.contains(domain) {
            return [.automatic, .button, .statusOnly]
        }
        return [.automatic, .statusOnly]
    }

    private static func automaticControlKind(for state: EntityState) -> EntityControlKind {
        if let light = LightControlState(state) { return .light(light) }
        if supportsToggle(state) { return .toggle }

        switch state.domain {
        case "climate":
            return .climate
        case "cover":
            let capabilities = openCloseCapabilities(for: state)
            guard capabilities.hasControl else { return .status }
            return .openClose(
                canOpen: capabilities.canOpen,
                canClose: capabilities.canClose,
                canStop: capabilities.canStop,
                canSetPosition: capabilities.canSetPosition
            )
        case "valve":
            let capabilities = openCloseCapabilities(for: state)
            guard capabilities.hasControl else { return .status }
            return .openClose(
                canOpen: capabilities.canOpen,
                canClose: capabilities.canClose,
                canStop: capabilities.canStop,
                canSetPosition: capabilities.canSetPosition
            )
        case "lock":
            return requiresCode(for: state) ? .status : .lockUnlock
        case "button", "input_button":
            return .momentary(label: "Appuyer")
        case "scene", "script":
            return .momentary(label: "Lancer")
        case "input_select", "select":
            guard let options = strictOptions(for: state), !options.isEmpty else { return .status }
            return .selection(options: options)
        case "input_number", "number":
            guard let control = numberControl(for: state) else { return .status }
            return .number(control)
        case "input_text", "text":
            return .text(textControl(for: state))
        case "date":
            return .dateTime(EntityDateTimeControl(hasDate: true, hasTime: false))
        case "time":
            return .dateTime(EntityDateTimeControl(hasDate: false, hasTime: true))
        case "datetime":
            return .dateTime(EntityDateTimeControl(hasDate: true, hasTime: true))
        case "input_datetime":
            let control = EntityDateTimeControl(
                hasDate: state.attributes["has_date"]?.boolValue == true,
                hasTime: state.attributes["has_time"]?.boolValue == true
            )
            return control.hasDate || control.hasTime ? .dateTime(control) : .status
        case "counter":
            return .counter
        case "timer":
            return .timer
        default:
            return .status
        }
    }

    public static func symbol(for state: EntityState?, shortcut: EntityShortcut? = nil) -> String {
        if let override = shortcut?.trimmedIcon {
            return override
        }

        guard let state else { return "questionmark.circle" }
        let isOn = state.isOn

        switch state.domain {
        case "light": return isOn ? "lightbulb.fill" : "lightbulb"
        case "switch", "input_boolean": return isOn ? "power.circle.fill" : "power.circle"
        case "fan": return "fan"
        case "climate": return "thermometer.medium"
        case "sensor": return sensorSymbol(deviceClass: state.deviceClass)
        case "binary_sensor": return binarySensorSymbol(deviceClass: state.deviceClass, isOn: isOn)
        case "cover", "garage_door": return coverSymbol(deviceClass: state.deviceClass, isOn: isOn)
        case "lock": return isOn ? "lock.fill" : "lock.open.fill"
        case "media_player": return isOn ? "play.circle.fill" : "play.circle"
        case "camera": return "video"
        case "person": return "person.crop.circle"
        case "device_tracker": return state.state == "home" ? "house.fill" : "location"
        case "weather": return "cloud.sun"
        case "vacuum": return "sparkles"
        case "automation": return "gearshape.2"
        case "scene": return "theatermasks"
        case "script": return "play.square.stack"
        case "button", "input_button": return "button.programmable"
        case "input_select", "select": return "list.bullet.circle"
        case "input_number", "number": return "slider.horizontal.3"
        case "input_text", "text": return "text.cursor"
        case "date": return "calendar"
        case "time": return "clock"
        case "datetime", "input_datetime": return "calendar.badge.clock"
        case "counter": return "number.circle"
        case "timer": return "timer"
        case "valve": return "arrow.left.arrow.right.circle"
        case "siren": return "speaker.wave.3.fill"
        case "remote": return "av.remote"
        case "humidifier": return "humidity"
        case "sun": return state.state == "above_horizon" ? "sun.max.fill" : "moon.stars.fill"
        case "alarm_control_panel": return "shield"
        case "calendar": return "calendar"
        case "update": return "arrow.triangle.2.circlepath"
        default: return "house"
        }
    }

    /// Compact, state-aware glyph used by the quick menu. Unlike the regular
    /// presentation symbol, this keeps meaning in the glyph's shape so the
    /// menu can stay monochrome and still communicate the current state.
    public static func menuSymbol(for state: EntityState?, shortcut: EntityShortcut? = nil) -> String {
        if let override = shortcut?.trimmedIcon {
            return override
        }

        guard let state else { return "questionmark.circle" }
        if state.domain == "climate" {
            if state.state == "off" { return "power" }
            let action = state.attributes["hvac_action"]?.stringValue ?? state.state
            switch action {
            case "heating", "preheating", "heat": return "flame"
            case "cooling", "cool", "defrosting": return "snowflake"
            case "drying", "dry": return "drop"
            case "fan", "fan_only": return "fan"
            case "heat_cool", "auto": return "arrow.triangle.2.circlepath"
            default: return "thermometer.medium"
            }
        }

        if state.domain == "sensor", state.deviceClass == "temperature",
           let rawValue = Double(state.state), rawValue.isFinite {
            let celsius = state.unitOfMeasurement?.lowercased().contains("f") == true
                ? (rawValue - 32) * 5 / 9
                : rawValue
            if celsius <= 18 { return "thermometer.low" }
            if celsius >= 25 { return "thermometer.high" }
            return "thermometer.medium"
        }

        return symbol(for: state, shortcut: shortcut)
    }

    public static func formattedState(
        _ state: EntityState?,
        decimalPlaces: Int? = nil,
        locale: Locale = .current
    ) -> String {
        guard let state else { return "État inconnu" }
        if state.isUnavailable { return state.state == "unavailable" ? "Indisponible" : "Inconnu" }

        let number: String? = if let decimalPlaces,
                                 let value = Double(state.state),
                                 value.isFinite {
            formattedNumber(value, decimalPlaces: decimalPlaces, locale: locale)
        } else {
            nil
        }

        if let unit = state.unitOfMeasurement, !unit.isEmpty {
            return "\(number ?? state.state)\u{00A0}\(unit)"
        }

        if let number { return number }

        if let semanticState = semanticState(for: state) { return semanticState }
        return humanized(state.state)
    }

    public static func climateOptionLabel(_ rawValue: String) -> String {
        climateOptionTranslations[rawValue] ?? humanized(rawValue)
    }

    private static func formattedNumber(
        _ value: Double,
        decimalPlaces: Int,
        locale: Locale
    ) -> String {
        let digits = min(max(decimalPlaces, 0), 6)
        return value.formatted(
            .number
                .locale(locale)
                .grouping(.never)
                .precision(.fractionLength(digits))
        )
    }

    private static func semanticState(for state: EntityState) -> String? {
        let raw = state.state
        switch state.domain {
        case "binary_sensor":
            guard raw == "on" || raw == "off" else { return nil }
            return binarySensorState(deviceClass: state.deviceClass, isOn: raw == "on")
        case "cover", "garage_door", "valve":
            return coverStateTranslations[raw]
        case "lock":
            return lockStateTranslations[raw]
        case "light":
            return onOff(raw, on: "Allumé", off: "Éteint")
        case "switch", "input_boolean", "automation", "remote":
            return onOff(raw, on: "Activé", off: "Désactivé")
        case "fan":
            return onOff(raw, on: "En marche", off: "À l’arrêt")
        case "update":
            return onOff(raw, on: "Mise à jour disponible", off: "À jour")
        case "climate":
            return climateModes.contains(raw) ? climateOptionLabel(raw) : nil
        case "person", "device_tracker":
            return presenceStateTranslations[raw]
        case "media_player":
            return mediaPlayerStateTranslations[raw]
        case "vacuum":
            return vacuumStateTranslations[raw]
        case "input_select", "select", "input_text", "text", "date", "time", "datetime", "input_datetime":
            if (state.domain == "input_text" || state.domain == "text"),
               state.attributes["mode"]?.stringValue == "password" {
                return "Valeur masquée"
            }
            return raw
        case "timer":
            return timerStateTranslations[raw]
        case "sun":
            return sunStateTranslations[raw]
        default:
            return genericStateTranslations[raw]
        }
    }

    private static let climateOptionTranslations: [String: String] = [
        "off": "Arrêt", "heat": "Chauffage", "cool": "Climatisation",
        "heat_cool": "Chauffage et climatisation", "auto": "Automatique",
        "dry": "Déshumidification", "fan_only": "Ventilation",
        "heating": "Chauffe", "cooling": "Refroidit", "drying": "Déshumidifie",
        "fan": "Ventile", "idle": "En attente", "defrosting": "Dégivrage",
        "preheating": "Préchauffage", "eco": "Éco", "comfort": "Confort",
        "away": "Absent", "home": "Maison", "sleep": "Nuit",
        "activity": "Activité", "boost": "Boost", "low": "Faible",
        "medium": "Moyenne", "high": "Élevée", "middle": "Moyenne",
        "quiet": "Silencieuse", "diffuse": "Diffusion", "on": "Activé",
        "both": "Verticale et horizontale", "vertical": "Verticale",
        "horizontal": "Horizontale"
    ]

    private static let climateModes: Set<String> = [
        "off", "heat", "cool", "heat_cool", "auto", "dry", "fan_only"
    ]
    private static let coverStateTranslations = [
        "open": "Ouvert", "closed": "Fermé",
        "opening": "Ouverture…", "closing": "Fermeture…"
    ]
    private static let lockStateTranslations = [
        "locked": "Verrouillé", "locking": "Verrouillage…",
        "unlocked": "Déverrouillé", "unlocking": "Déverrouillage…",
        "open": "Ouvert", "opening": "Ouverture…", "jammed": "Bloqué"
    ]
    private static let presenceStateTranslations = [
        "home": "À la maison", "not_home": "Absent"
    ]
    private static let mediaPlayerStateTranslations = [
        "off": "Éteint", "on": "Allumé", "playing": "Lecture",
        "paused": "En pause", "buffering": "Chargement…",
        "idle": "Inactif", "standby": "En veille"
    ]
    private static let vacuumStateTranslations = [
        "cleaning": "Nettoyage", "returning": "Retour à la base",
        "docked": "Sur sa base", "paused": "En pause", "idle": "Inactif",
        "error": "Erreur", "off": "Éteint"
    ]
    private static let timerStateTranslations = [
        "active": "En cours", "paused": "En pause", "idle": "Arrêté"
    ]
    private static let sunStateTranslations = [
        "above_horizon": "Jour", "below_horizon": "Nuit"
    ]
    private static let genericStateTranslations = [
        "on": "Actif", "off": "Inactif", "active": "Actif", "idle": "Inactif",
        "open": "Ouvert", "closed": "Fermé"
    ]

    private static func binarySensorState(deviceClass: String?, isOn: Bool) -> String {
        switch deviceClass {
        case "door", "garage_door", "opening", "window":
            return isOn ? "Ouvert" : "Fermé"
        case "lock":
            return isOn ? "Déverrouillé" : "Verrouillé"
        case "motion":
            return isOn ? "Mouvement détecté" : "Aucun mouvement"
        case "occupancy":
            return isOn ? "Occupé" : "Libre"
        case "presence":
            return isOn ? "Présent" : "Absent"
        case "connectivity":
            return isOn ? "Connecté" : "Déconnecté"
        case "moisture":
            return isOn ? "Humide" : "Sec"
        case "smoke":
            return isOn ? "Fumée détectée" : "Aucune fumée"
        case "carbon_monoxide", "co":
            return isOn ? "Monoxyde de carbone détecté" : "Aucun monoxyde de carbone"
        case "gas":
            return isOn ? "Gaz détecté" : "Aucun gaz"
        case "problem":
            return isOn ? "Problème détecté" : "Aucun problème"
        case "safety":
            return isOn ? "Danger" : "Sûr"
        case "tamper":
            return isOn ? "Sabotage détecté" : "Aucun sabotage"
        case "sound":
            return isOn ? "Son détecté" : "Aucun son"
        case "vibration":
            return isOn ? "Vibration détectée" : "Aucune vibration"
        case "light":
            return isOn ? "Lumière détectée" : "Aucune lumière"
        case "moving":
            return isOn ? "En mouvement" : "À l’arrêt"
        case "running":
            return isOn ? "En marche" : "À l’arrêt"
        case "plug":
            return isOn ? "Branché" : "Débranché"
        case "power":
            return isOn ? "Sous tension" : "Hors tension"
        case "battery":
            return isOn ? "Batterie faible" : "Batterie normale"
        case "battery_charging":
            return isOn ? "En charge" : "Pas en charge"
        case "cold":
            return isOn ? "Froid détecté" : "Température normale"
        case "heat":
            return isOn ? "Chaleur détectée" : "Température normale"
        case "update":
            return isOn ? "Mise à jour disponible" : "À jour"
        default:
            return isOn ? "Actif" : "Inactif"
        }
    }

    private static func onOff(_ raw: String, on: String, off: String) -> String? {
        if raw == "on" { return on }
        if raw == "off" { return off }
        return nil
    }

    private static func humanized(_ raw: String) -> String {
        raw.replacingOccurrences(of: "_", with: " ").capitalized
    }

    public static func action(
        for desiredState: Bool?,
        state: EntityState,
        shortcut: EntityShortcut
    ) -> ServiceCall? {
        guard shortcut.displayMode != .statusOnly else { return nil }

        if shortcut.hasCustomService {
            var data = shortcut.serviceData
            if data["entity_id"] == nil { data["entity_id"] = .string(state.entityID) }
            return ServiceCall(
                domain: shortcut.serviceDomain.trimmingCharacters(in: .whitespacesAndNewlines),
                service: shortcut.serviceName.trimmingCharacters(in: .whitespacesAndNewlines),
                data: data
            )
        }

        let turnOn = desiredState ?? !state.isOn
        switch state.domain {
        case "light":
            guard let light = LightControlState(state) else { return nil }
            return turnOn ? light.turnOn() : light.turnOff()
        case "lock":
            guard !requiresCode(for: state) else { return nil }
            return ServiceCall(domain: "lock", service: turnOn ? "lock" : "unlock", entityID: state.entityID)
        case "cover":
            let capabilities = openCloseCapabilities(for: state)
            guard turnOn ? capabilities.canOpen : capabilities.canClose else { return nil }
            return ServiceCall(domain: "cover", service: turnOn ? "open_cover" : "close_cover", entityID: state.entityID)
        case "valve":
            let capabilities = openCloseCapabilities(for: state)
            guard turnOn ? capabilities.canOpen : capabilities.canClose else { return nil }
            return ServiceCall(domain: "valve", service: turnOn ? "open_valve" : "close_valve", entityID: state.entityID)
        case "button":
            return ServiceCall(domain: "button", service: "press", entityID: state.entityID)
        case "input_button":
            return ServiceCall(domain: "input_button", service: "press", entityID: state.entityID)
        case "scene":
            return ServiceCall(domain: "scene", service: "turn_on", entityID: state.entityID)
        case "script":
            return ServiceCall(domain: "script", service: "turn_on", entityID: state.entityID)
        case "vacuum":
            guard supportsToggle(state) else { return nil }
            return ServiceCall(domain: "vacuum", service: turnOn ? "start" : "stop", entityID: state.entityID)
        case "climate":
            guard let climate = ClimateControlState(state) else { return nil }
            if turnOn {
                return climate.turnOn()
            }
            return climate.turnOff() ?? climate.setHVACMode("off")
        case "fan", "media_player", "siren":
            guard supportsToggle(state) else { return nil }
            return ServiceCall(domain: state.domain, service: turnOn ? "turn_on" : "turn_off", entityID: state.entityID)
        case "group":
            guard supportsToggle(state) else { return nil }
            return ServiceCall(
                domain: "homeassistant",
                service: turnOn ? "turn_on" : "turn_off",
                entityID: state.entityID
            )
        case let domain where alwaysToggleDomains.contains(domain):
            return ServiceCall(domain: state.domain, service: turnOn ? "turn_on" : "turn_off", entityID: state.entityID)
        default:
            return nil
        }
    }

    public static func selectionAction(option: String, state: EntityState) -> ServiceCall? {
        guard (state.domain == "input_select" || state.domain == "select"),
              let options = strictOptions(for: state),
              options.contains(option) else { return nil }
        return ServiceCall(
            domain: state.domain,
            service: "select_option",
            data: [
                "entity_id": .string(state.entityID),
                "option": .string(option)
            ]
        )
    }

    public static func openClosePositionAction(
        position: Double,
        state: EntityState
    ) -> ServiceCall? {
        guard position.isFinite,
              state.domain == "cover" || state.domain == "valve",
              openCloseCapabilities(for: state).canSetPosition else { return nil }
        let normalizedPosition = min(max(position, 0), 100).rounded()
        let service = state.domain == "cover" ? "set_cover_position" : "set_valve_position"
        return ServiceCall(
            domain: state.domain,
            service: service,
            data: [
                "entity_id": .string(state.entityID),
                "position": .number(normalizedPosition)
            ]
        )
    }

    public static func openCloseStopAction(state: EntityState) -> ServiceCall? {
        guard state.domain == "cover" || state.domain == "valve",
              openCloseCapabilities(for: state).canStop else { return nil }
        return ServiceCall(
            domain: state.domain,
            service: state.domain == "cover" ? "stop_cover" : "stop_valve",
            entityID: state.entityID
        )
    }

    public static func numberAction(value: Double, state: EntityState) -> ServiceCall? {
        guard value.isFinite,
              (state.domain == "input_number" || state.domain == "number"),
              let control = numberControl(for: state) else { return nil }
        let clamped = min(max(value, control.minimum), control.maximum)
        let steps = ((clamped - control.minimum) / control.step).rounded()
        let normalized = min(
            max(control.minimum + steps * control.step, control.minimum),
            control.maximum
        )
        return ServiceCall(
            domain: state.domain,
            service: "set_value",
            data: [
                "entity_id": .string(state.entityID),
                "value": .number(normalized)
            ]
        )
    }

    public static func textAction(value: String, state: EntityState) -> ServiceCall? {
        guard state.domain == "input_text" || state.domain == "text" else { return nil }
        let control = textControl(for: state)
        let scalarCount = value.unicodeScalars.count
        guard scalarCount >= control.minimumLength,
              scalarCount <= control.maximumLength,
              matchesTextPattern(value, pattern: control.pattern) else { return nil }
        return ServiceCall(
            domain: state.domain,
            service: "set_value",
            data: [
                "entity_id": .string(state.entityID),
                "value": .string(value)
            ]
        )
    }

    public static func dateTimeAction(
        value: Date,
        state: EntityState,
        timeZone: TimeZone = .current
    ) -> ServiceCall? {
        let control: EntityDateTimeControl
        switch state.domain {
        case "date":
            control = EntityDateTimeControl(hasDate: true, hasTime: false)
        case "time":
            control = EntityDateTimeControl(hasDate: false, hasTime: true)
        case "datetime":
            control = EntityDateTimeControl(hasDate: true, hasTime: true)
        case "input_datetime":
            control = EntityDateTimeControl(
                hasDate: state.attributes["has_date"]?.boolValue == true,
                hasTime: state.attributes["has_time"]?.boolValue == true
            )
        default:
            return nil
        }
        guard control.hasDate || control.hasTime else { return nil }

        let key: String
        let format: String
        if control.hasDate && control.hasTime {
            key = "datetime"
            format = state.domain == "datetime"
                ? "yyyy-MM-dd'T'HH:mm:ssXXX"
                : "yyyy-MM-dd HH:mm:ss"
        } else if control.hasDate {
            key = "date"
            format = "yyyy-MM-dd"
        } else {
            key = "time"
            format = "HH:mm:ss"
        }

        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = format

        return ServiceCall(
            domain: state.domain,
            service: state.domain == "input_datetime" ? "set_datetime" : "set_value",
            data: [
                "entity_id": .string(state.entityID),
                key: .string(formatter.string(from: value))
            ]
        )
    }

    public static func counterAction(_ command: CounterCommand, state: EntityState) -> ServiceCall? {
        guard state.domain == "counter" else { return nil }
        return ServiceCall(domain: "counter", service: command.rawValue, entityID: state.entityID)
    }

    public static func timerAction(_ command: TimerCommand, state: EntityState) -> ServiceCall? {
        guard state.domain == "timer" else { return nil }
        return ServiceCall(domain: "timer", service: command.rawValue, entityID: state.entityID)
    }

    private static let alwaysToggleDomains: Set<String> = [
        "light", "switch", "input_boolean", "automation",
        "remote", "humidifier"
    ]

    private static let momentaryDomains: Set<String> = [
        "button", "input_button", "scene", "script"
    ]

    private static func supportsToggle(_ state: EntityState) -> Bool {
        if alwaysToggleDomains.contains(state.domain) { return true }
        switch state.domain {
        case "group":
            return state.state == "on" || state.state == "off"
        case "fan":
            let required = 16 | 32 // TURN_OFF | TURN_ON
            return state.supportedFeatures & required == required
        case "media_player":
            let required = 128 | 256 // TURN_ON | TURN_OFF
            return state.supportedFeatures & required == required
        case "vacuum":
            let required = 8 | 8192 // STOP | START
            return state.supportedFeatures & required == required
        case "siren":
            let required = 1 | 2 // TURN_ON | TURN_OFF
            return state.supportedFeatures & required == required
        default:
            return false
        }
    }

    private struct OpenCloseCapabilities {
        let canOpen: Bool
        let canClose: Bool
        let canStop: Bool
        let canSetPosition: Bool

        var hasControl: Bool {
            canOpen || canClose || canStop || canSetPosition
        }
    }

    private static func openCloseCapabilities(for state: EntityState) -> OpenCloseCapabilities {
        OpenCloseCapabilities(
            canOpen: state.supportedFeatures & 1 != 0,
            canClose: state.supportedFeatures & 2 != 0,
            canStop: state.supportedFeatures & 8 != 0,
            canSetPosition: state.supportedFeatures & 4 != 0
        )
    }

    private static func requiresCode(for state: EntityState) -> Bool {
        guard let format = state.attributes["code_format"]?.stringValue else { return false }
        return !format.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static func domain(from entityID: String) -> String {
        entityID.split(separator: ".", maxSplits: 1).first.map(String.init) ?? ""
    }

    private static func strictOptions(for state: EntityState) -> [String]? {
        guard let values = state.attributes["options"]?.arrayValue,
              !values.isEmpty else { return nil }
        var options: [String] = []
        var seen = Set<String>()
        options.reserveCapacity(values.count)
        for value in values {
            guard case .string(let option) = value else { return nil }
            if seen.insert(option).inserted {
                options.append(option)
            }
        }
        return options
    }

    private static func numberControl(for state: EntityState) -> EntityNumberControl? {
        guard let minimum = state.minimumValue,
              let maximum = state.maximumValue,
              minimum.isFinite,
              maximum.isFinite,
              maximum > minimum else { return nil }
        let valueRange = maximum - minimum
        let configuredStep = state.valueStep
        let step = if let configuredStep,
                      configuredStep.isFinite,
                      configuredStep > 0 {
            min(configuredStep, valueRange)
        } else {
            defaultNumberStep(for: valueRange)
        }
        return EntityNumberControl(minimum: minimum, maximum: maximum, step: step)
    }

    private static func defaultNumberStep(for valueRange: Double) -> Double {
        var step = 1.0
        while valueRange <= step {
            step /= 10
        }
        return step
    }

    private static func textControl(for state: EntityState) -> EntityTextControl {
        let defaultMaximum = state.domain == "input_text" ? 100 : 255
        let minimum = max(state.attributes["min"]?.intValue ?? 0, 0)
        let maximum = min(max(state.attributes["max"]?.intValue ?? defaultMaximum, minimum), 255)
        return EntityTextControl(
            minimumLength: minimum,
            maximumLength: maximum,
            isSecure: state.attributes["mode"]?.stringValue == "password",
            pattern: state.attributes["pattern"]?.stringValue
        )
    }

    private static func matchesTextPattern(_ value: String, pattern: String?) -> Bool {
        guard let pattern else { return true }
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return false }
        let fullRange = NSRange(value.startIndex..<value.endIndex, in: value)
        guard let match = expression.firstMatch(in: value, range: fullRange) else { return false }
        return match.range.location == 0
    }

    private static func sensorSymbol(deviceClass: String?) -> String {
        switch deviceClass {
        case "temperature": "thermometer.medium"
        case "humidity": "humidity"
        case "battery": "battery.75percent"
        case "power", "energy": "bolt.fill"
        case "pressure": "gauge.with.dots.needle.50percent"
        case "illuminance": "sun.max"
        case "signal_strength": "wifi"
        case "timestamp", "date", "duration": "clock"
        case "monetary": "eurosign.circle"
        case "volume": "drop"
        case "weight": "scalemass"
        default: "gauge.with.dots.needle.33percent"
        }
    }

    private static func binarySensorSymbol(deviceClass: String?, isOn: Bool) -> String {
        switch deviceClass {
        case "door": isOn ? "door.left.hand.open" : "door.left.hand.closed"
        case "garage_door": isOn ? "door.garage.open" : "door.garage.closed"
        case "window", "opening": isOn ? "window.vertical.open" : "window.vertical.closed"
        case "motion", "occupancy", "presence": isOn ? "figure.walk.motion" : "figure.stand"
        case "smoke": isOn ? "smoke.fill" : "smoke"
        case "moisture": isOn ? "drop.triangle.fill" : "drop.triangle"
        case "battery": isOn ? "battery.0percent" : "battery.100percent"
        case "plug", "power": isOn ? "powerplug.fill" : "powerplug"
        case "safety", "problem", "tamper": isOn ? "exclamationmark.triangle.fill" : "checkmark.shield"
        case "connectivity": isOn ? "network" : "network.slash"
        default: isOn ? "circle.fill" : "circle"
        }
    }

    private static func coverSymbol(deviceClass: String?, isOn: Bool) -> String {
        switch deviceClass {
        case "garage": return isOn ? "door.garage.open" : "door.garage.closed"
        case "door": return isOn ? "door.left.hand.open" : "door.left.hand.closed"
        case "window": return isOn ? "window.vertical.open" : "window.vertical.closed"
        case "gate": return isOn ? "entry.lever.keypad" : "entry.lever.keypad"
        case "awning", "blind", "curtain", "shade", "shutter":
            return isOn ? "window.shade.open" : "window.shade.closed"
        default: return isOn ? "rectangle.portrait.and.arrow.right" : "rectangle.portrait"
        }
    }
}

public struct ServiceCall: Equatable, Sendable {
    public let domain: String
    public let service: String
    public let data: [String: JSONValue]

    public init(domain: String, service: String, data: [String: JSONValue]) {
        self.domain = domain
        self.service = service
        self.data = data
    }

    public init(domain: String, service: String, entityID: String) {
        self.init(domain: domain, service: service, data: ["entity_id": .string(entityID)])
    }
}
