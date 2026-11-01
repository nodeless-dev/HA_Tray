import AppKit
import HomeAssistantCore
import QuartzCore
import SwiftUI

enum ReferenceMenuMetrics {
    static let width: CGFloat = 260
    static let rowHeight: CGFloat = 28
    static let outerInset: CGFloat = 4
    static let contentInset: CGFloat = 8
    static let iconSize: CGFloat = 14
    static let switchWidth: CGFloat = 28
    static let switchHeight: CGFloat = 16
    static let sliderWidth: CGFloat = 60
    static let sliderHeight: CGFloat = 12
    static let trailingStateWidth: CGFloat = 80
    static let climateTemperatureWidth: CGFloat = 31
    static let maximumVisibleRows = 10
}

enum ReferenceMenuColors {
    static let controlTrack = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 0.35, alpha: 1)
            : NSColor(white: 0.65, alpha: 1)
    }
    static let switchOn = NSColor(red: 0.22, green: 0.78, blue: 0.45, alpha: 1)
    static let sliderLight = NSColor(red: 0.95, green: 0.60, blue: 0.20, alpha: 1)
}

/// Compact switch used by the reference menu. Its fixed geometry prevents the
/// varying intrinsic widths of SwiftUI's native Toggle from moving columns.
struct CompactMenuToggle: NSViewRepresentable {
    let isOn: Bool
    let isEnabled: Bool
    let action: (Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> CompactMenuToggleControl {
        let control = CompactMenuToggleControl()
        control.setOn(isOn, animated: false)
        control.isEnabled = isEnabled
        context.coordinator.wasEnabled = isEnabled
        control.onToggle = { desiredState in
            context.coordinator.pendingDesiredState = desiredState
            action(desiredState)
        }
        return control
    }

    func updateNSView(_ control: CompactMenuToggleControl, context: Context) {
        let coordinator = context.coordinator
        let wasEnabled = coordinator.wasEnabled
        coordinator.wasEnabled = isEnabled
        control.onToggle = { desiredState in
            coordinator.pendingDesiredState = desiredState
            action(desiredState)
        }
        control.isEnabled = isEnabled

        if let pendingState = coordinator.pendingDesiredState {
            if isOn == pendingState || (!wasEnabled && isEnabled) {
                // Home Assistant has confirmed the optimistic value, or the
                // request has ended and its authoritative state is available.
                coordinator.pendingDesiredState = nil
                control.setOn(isOn, animated: control.window != nil)
            } else {
                // Publishing the busy state happens before Home Assistant's
                // response. Keep the user's value instead of animating back
                // and forth while that request is in flight.
                control.setOn(pendingState, animated: false)
            }
        } else {
            control.setOn(isOn, animated: control.window != nil)
        }
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize,
        nsView: CompactMenuToggleControl,
        context: Context
    ) -> CGSize? {
        CGSize(
            width: ReferenceMenuMetrics.switchWidth,
            height: ReferenceMenuMetrics.switchHeight
        )
    }

    final class Coordinator {
        var pendingDesiredState: Bool?
        var wasEnabled = true
    }
}

/// AppKit control matching Itsyhome's compact switch geometry, colors and
/// spring movement. Keeping it outside SwiftUI's Button styling also prevents
/// menu hover effects from shifting or recoloring the switch.
final class CompactMenuToggleControl: NSControl {
    var onToggle: ((Bool) -> Void)?

    private(set) var isOn = false
    private let trackLayer = CALayer()
    private let thumbShadowLayer = CALayer()
    private let thumbLayer = CALayer()
    private var trackingAreaReference: NSTrackingArea?
    private var isMouseDown = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configure()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configure()
    }

    override var intrinsicContentSize: NSSize {
        NSSize(
            width: ReferenceMenuMetrics.switchWidth,
            height: ReferenceMenuMetrics.switchHeight
        )
    }

    override var isEnabled: Bool {
        didSet {
            alphaValue = isEnabled ? 1 : 0.55
            setAccessibilityEnabled(isEnabled)
        }
    }

    func setOn(_ newValue: Bool, animated: Bool) {
        guard newValue != isOn else { return }
        isOn = newValue
        setAccessibilityValue(isOn ? 1 : 0)
        animated ? animateToggle() : layoutLayers()
        if !animated { updateColors() }
    }

    private func configure() {
        wantsLayer = true
        layer?.masksToBounds = false

        trackLayer.cornerRadius = ReferenceMenuMetrics.switchHeight / 2
        trackLayer.masksToBounds = true
        layer?.addSublayer(trackLayer)

        thumbShadowLayer.cornerRadius = 6
        thumbShadowLayer.shadowColor = NSColor.black.cgColor
        thumbShadowLayer.shadowOffset = CGSize(width: 0, height: 1)
        thumbShadowLayer.shadowRadius = 2
        thumbShadowLayer.shadowOpacity = 0.2
        layer?.addSublayer(thumbShadowLayer)

        thumbLayer.cornerRadius = 6
        thumbLayer.masksToBounds = true
        layer?.addSublayer(thumbLayer)

        setAccessibilityElement(true)
        setAccessibilityRole(.checkBox)
        setAccessibilityValue(0)
        updateColors()
        layoutLayers()
    }

    override func layout() {
        super.layout()
        layoutLayers()
    }

    private var thumbFrame: CGRect {
        let thumbSize: CGFloat = 12
        let padding: CGFloat = 2
        let trackX = (bounds.width - ReferenceMenuMetrics.switchWidth) / 2
        let trackY = (bounds.height - ReferenceMenuMetrics.switchHeight) / 2
        let thumbX = isOn
            ? trackX + ReferenceMenuMetrics.switchWidth - thumbSize - padding
            : trackX + padding
        return CGRect(
            x: thumbX,
            y: trackY + (ReferenceMenuMetrics.switchHeight - thumbSize) / 2,
            width: thumbSize,
            height: thumbSize
        )
    }

    private func layoutLayers() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        trackLayer.frame = CGRect(
            x: (bounds.width - ReferenceMenuMetrics.switchWidth) / 2,
            y: (bounds.height - ReferenceMenuMetrics.switchHeight) / 2,
            width: ReferenceMenuMetrics.switchWidth,
            height: ReferenceMenuMetrics.switchHeight
        )
        thumbLayer.frame = thumbFrame
        thumbShadowLayer.frame = thumbFrame
        thumbShadowLayer.backgroundColor = NSColor.white.cgColor
        CATransaction.commit()
    }

    private func updateColors() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            trackLayer.backgroundColor = (
                isOn ? ReferenceMenuColors.switchOn : ReferenceMenuColors.controlTrack
            ).cgColor
            thumbLayer.backgroundColor = NSColor.white.cgColor
        }
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func animateToggle() {
        let destination = thumbFrame
        let positionAnimation = CASpringAnimation(keyPath: "position")
        positionAnimation.fromValue = thumbLayer.position
        positionAnimation.toValue = CGPoint(x: destination.midX, y: destination.midY)
        positionAnimation.damping = 15
        positionAnimation.stiffness = 300
        positionAnimation.mass = 1
        positionAnimation.duration = positionAnimation.settlingDuration

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        thumbLayer.add(positionAnimation, forKey: "position")
        thumbShadowLayer.add(positionAnimation, forKey: "position")
        thumbLayer.position = CGPoint(x: destination.midX, y: destination.midY)
        thumbShadowLayer.position = CGPoint(x: destination.midX, y: destination.midY)

        let colorAnimation = CABasicAnimation(keyPath: "backgroundColor")
        let destinationColor = (
            isOn ? ReferenceMenuColors.switchOn : ReferenceMenuColors.controlTrack
        ).cgColor
        colorAnimation.fromValue = trackLayer.backgroundColor
        colorAnimation.toValue = destinationColor
        colorAnimation.duration = 0.15
        trackLayer.add(colorAnimation, forKey: "backgroundColor")
        trackLayer.backgroundColor = destinationColor
        CATransaction.commit()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaReference { removeTrackingArea(trackingAreaReference) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways],
            owner: self,
            userInfo: nil
        )
        trackingAreaReference = area
        addTrackingArea(area)
    }

    override func mouseEntered(with event: NSEvent) { NSCursor.pointingHand.push() }
    override func mouseExited(with event: NSEvent) { NSCursor.pop() }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        isMouseDown = bounds.contains(convert(event.locationInWindow, from: nil))
    }

    override func mouseUp(with event: NSEvent) {
        guard isEnabled, isMouseDown else { return }
        isMouseDown = false
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        setOn(!isOn, animated: true)
        onToggle?(isOn)
    }
}

/// AppKit-backed menu slider adapted from Itsyhome's MIT-licensed
/// `ModernSlider`. It draws exactly one 6 pt track and one 12 pt thumb, unlike
/// NSSlider/SwiftUI Slider whose menu rendering adds an unwanted baseline.
struct CompactMenuSlider: NSViewRepresentable {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let isEnabled: Bool
    let isHighlighted: Bool
    let progressColor: NSColor
    let onChange: (Double) -> Void
    let onCommit: (Double) -> Void

    func makeNSView(context: Context) -> CompactMenuSliderControl {
        let control = CompactMenuSliderControl()
        control.minimumValue = range.lowerBound
        control.maximumValue = range.upperBound
        control.progressColor = progressColor
        control.onChange = { newValue in
            value = newValue
            onChange(newValue)
        }
        control.onCommit = { newValue in
            value = newValue
            onCommit(newValue)
        }
        return control
    }

    func updateNSView(_ control: CompactMenuSliderControl, context: Context) {
        control.minimumValue = range.lowerBound
        control.maximumValue = range.upperBound
        control.isEnabled = isEnabled
        control.usesHighlightedAppearance = isHighlighted
        control.progressColor = progressColor
        if !control.isDragging {
            control.value = value
        }
    }
}

final class CompactMenuSliderControl: NSControl {
    var minimumValue = 0.0 { didSet { updateGeometry() } }
    var maximumValue = 100.0 { didSet { updateGeometry() } }
    var value = 0.0 {
        didSet {
            value = min(max(value, minimumValue), maximumValue)
            updateGeometry()
        }
    }
    var usesHighlightedAppearance = false { didSet { updateColors() } }
    var progressColor = ReferenceMenuColors.sliderLight { didSet { updateColors() } }
    var onChange: ((Double) -> Void)?
    var onCommit: ((Double) -> Void)?
    fileprivate(set) var isDragging = false

    private let trackLayer = CALayer()
    private let progressLayer = CALayer()
    private let thumbShadowLayer = CALayer()
    private let thumbLayer = CALayer()
    private var trackingAreaReference: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configure()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configure()
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: ReferenceMenuMetrics.sliderWidth, height: ReferenceMenuMetrics.sliderHeight)
    }

    private func configure() {
        wantsLayer = true
        layer?.masksToBounds = false
        [trackLayer, progressLayer, thumbShadowLayer, thumbLayer].forEach {
            layer?.addSublayer($0)
        }
        trackLayer.cornerRadius = 3
        progressLayer.cornerRadius = 3
        thumbLayer.cornerRadius = 6
        thumbShadowLayer.cornerRadius = 6
        thumbShadowLayer.shadowColor = NSColor.black.cgColor
        thumbShadowLayer.shadowOffset = CGSize(width: 0, height: 1)
        thumbShadowLayer.shadowRadius = 2
        thumbShadowLayer.shadowOpacity = 0.2
        updateColors()
    }

    override func layout() {
        super.layout()
        updateGeometry()
    }

    private func updateGeometry() {
        guard layer != nil else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        let thumbSize: CGFloat = 12
        let trackHeight: CGFloat = 6
        let trackX = thumbSize / 2
        let trackWidth = max(bounds.width - thumbSize, 1)
        let trackY = (bounds.height - trackHeight) / 2
        let span = maximumValue - minimumValue
        let fraction = span > 0 ? (value - minimumValue) / span : 0
        let progress = CGFloat(min(max(fraction, 0), 1))
        let thumbX = trackX + progress * trackWidth - thumbSize / 2
        let thumbY = (bounds.height - thumbSize) / 2

        trackLayer.frame = CGRect(x: trackX, y: trackY, width: trackWidth, height: trackHeight)
        progressLayer.frame = CGRect(x: trackX, y: trackY, width: progress * trackWidth, height: trackHeight)
        let thumbFrame = CGRect(x: thumbX, y: thumbY, width: thumbSize, height: thumbSize)
        thumbLayer.frame = thumbFrame
        thumbShadowLayer.frame = thumbFrame
        thumbShadowLayer.backgroundColor = NSColor.white.cgColor
        CATransaction.commit()
    }

    private func updateColors() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            trackLayer.backgroundColor = ReferenceMenuColors.controlTrack.cgColor
            progressLayer.backgroundColor = progressColor.cgColor
            thumbLayer.backgroundColor = NSColor.white.cgColor
        }
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaReference { removeTrackingArea(trackingAreaReference) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways],
            owner: self,
            userInfo: nil
        )
        trackingAreaReference = area
        addTrackingArea(area)
    }

    override func mouseEntered(with event: NSEvent) {
        if !isDragging { setThumbScale(1.1) }
        NSCursor.pointingHand.push()
    }

    override func mouseExited(with event: NSEvent) {
        if !isDragging { setThumbScale(1) }
        NSCursor.pop()
    }

    private func setThumbScale(_ scale: CGFloat) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.15)
        let transform = CGAffineTransform(scaleX: scale, y: scale)
        thumbLayer.setAffineTransform(transform)
        thumbShadowLayer.setAffineTransform(transform)
        CATransaction.commit()
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        isDragging = true
        updateValue(with: event, commit: false)

        guard let window else {
            isDragging = false
            return
        }
        while isDragging {
            guard let nextEvent = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) else {
                continue
            }
            switch nextEvent.type {
            case .leftMouseDragged:
                updateValue(with: nextEvent, commit: false)
            case .leftMouseUp:
                updateValue(with: nextEvent, commit: true)
                isDragging = false
            default:
                break
            }
        }
    }

    private func updateValue(with event: NSEvent, commit: Bool) {
        let location = convert(event.locationInWindow, from: nil)
        let trackWidth = max(bounds.width - 12, 1)
        let fraction = min(max((location.x - 6) / trackWidth, 0), 1)
        value = minimumValue + Double(fraction) * (maximumValue - minimumValue)
        if commit {
            onCommit?(value)
        } else {
            onChange?(value)
        }
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .slider }
    override func accessibilityValue() -> Any? { value }
    override func accessibilityMinValue() -> Any? { minimumValue }
    override func accessibilityMaxValue() -> Any? { maximumValue }
}

@MainActor
enum ReferenceMenuIcons {
    private static var cache: [String: NSImage] = [:]

    static func image(named name: String, filled: Bool = false) -> NSImage? {
        let candidates = filled ? ["ph.\(name).fill", "ph.\(name)"] : ["ph.\(name)"]
        for resourceName in candidates {
            if let cached = cache[resourceName] { return cached }
            guard let url = Bundle.module.url(
                forResource: resourceName,
                withExtension: "svg"
            ), let image = NSImage(contentsOf: url) else { continue }
            image.isTemplate = true
            cache[resourceName] = image
            return image
        }
        return nil
    }

    static func name(for state: EntityState?) -> String {
        guard let state else { return "question" }
        switch state.domain {
        case "light": return "lightbulb"
        case "switch", "input_boolean": return "power"
        case "fan": return "fan"
        case "climate":
            let activity = state.attributes["hvac_action"]?.stringValue?.lowercased()
            switch activity == nil || activity == "idle" ? state.state.lowercased() : activity! {
            case "heat", "heating", "preheating": return "fire"
            case "cool", "cooling", "defrosting": return "snowflake"
            case "dry", "drying": return "drop"
            case "fan", "fan_only": return "fan"
            case "auto", "heat_cool": return "arrows-left-right"
            default: return "thermometer-simple"
            }
        case "sensor": return sensorName(deviceClass: state.deviceClass)
        case "binary_sensor": return binarySensorName(state: state)
        case "cover", "garage_door": return coverName(state: state)
        case "lock": return state.isOn ? "lock-open" : "lock"
        case "media_player": return "play-circle"
        case "camera": return "video-camera"
        case "person": return "person"
        case "device_tracker": return state.state == "home" ? "house" : "map-pin"
        case "weather": return "cloud-sun"
        case "vacuum": return "sparkle"
        case "automation": return "gear-six"
        case "scene": return "mask-happy"
        case "script": return "play"
        case "button", "input_button": return "cursor-click"
        case "input_select", "select": return "list"
        case "input_number", "number": return "sliders-horizontal"
        case "input_text", "text": return "text-t"
        case "date", "calendar": return "calendar"
        case "time": return "clock"
        case "datetime", "input_datetime": return "calendar-dots"
        case "counter": return "number-circle-one"
        case "timer": return "timer"
        case "valve": return "pipe"
        case "siren": return "speaker-high"
        case "remote": return "device-mobile"
        case "humidifier": return "drop-half"
        case "sun": return state.state == "above_horizon" ? "sun" : "moon-stars"
        case "alarm_control_panel": return "shield"
        case "update": return "arrows-clockwise"
        default: return "circle"
        }
    }

    static func name(forCategorySymbol symbol: String) -> String {
        switch symbol {
        case "house", "house.fill": "house"
        case "lightbulb", "lightbulb.fill": "lightbulb"
        case "thermometer", "thermometer.medium": "thermometer"
        case "power", "power.circle", "power.circle.fill": "power"
        case "gauge.with.dots.needle.bottom.50percent", "sensor": "gauge"
        case "rectangle.portrait.and.arrow.right": "door"
        case "lock": "lock"
        case "fan": "fan"
        case "play.rectangle": "play-circle"
        case "list.bullet.rectangle": "list"
        case "switch.2": "power"
        case "button.programmable": "cursor-click"
        case "circle.circle", "sparkles": "sparkle"
        case "scroll": "play"
        case "gearshape.2": "gear-six"
        default: "circle"
        }
    }

    static func name(for category: AutomaticMenuCategory) -> String {
        if case .area = category.kind {
            return roomName(category.title)
        }
        return name(forCategorySymbol: category.symbol)
    }

    private static func sensorName(deviceClass: String?) -> String {
        switch deviceClass {
        case "temperature": "thermometer"
        case "humidity": "drop-half"
        case "battery": "battery-medium"
        case "power", "energy": "lightning"
        case "illuminance": "sun"
        case "pressure": "gauge"
        case "carbon_dioxide", "carbon_monoxide", "aqi", "volatile_organic_compounds": "wind"
        default: "gauge"
        }
    }

    private static func binarySensorName(state: EntityState) -> String {
        switch state.deviceClass {
        case "door", "garage_door", "opening": return state.isOn ? "door-open" : "door"
        case "window": return "browser"
        case "motion": return "footprints"
        case "occupancy", "presence": return "person"
        case "moisture": return "drop"
        case "smoke": return "cloud-fog"
        case "carbon_monoxide", "gas": return "cloud-warning"
        case "connectivity": return "wifi-high"
        case "battery", "battery_charging": return "battery-medium"
        case "plug", "power": return "plug"
        default: return "circle"
        }
    }

    private static func coverName(state: EntityState) -> String {
        switch state.deviceClass {
        case "garage": return "garage"
        case "blind", "curtain", "shade", "shutter": return "arrows-out-line-vertical"
        case "window": return "browser"
        default: return state.isOn ? "door-open" : "door"
        }
    }

    private static func roomName(_ title: String) -> String {
        let value = title.folding(
            options: [.caseInsensitive, .diacriticInsensitive],
            locale: .current
        )
        if value.contains("salon") || value.contains("sejour") || value.contains("living") {
            return "couch"
        }
        if value.contains("chambre") || value.contains("bedroom") {
            return "bed"
        }
        if value.contains("cuisine") || value.contains("kitchen") {
            return "cooking-pot"
        }
        if value.contains("bain") || value.contains("bathroom") {
            return "bathtub"
        }
        if value.contains("bureau") || value.contains("office") {
            return "desktop"
        }
        if value.contains("manger") || value.contains("dining") {
            return "fork-knife"
        }
        if value.contains("buanderie") || value.contains("laundry") {
            return "washing-machine"
        }
        if value.contains("escalier") || value.contains("hall") || value.contains("couloir") {
            return "stairs"
        }
        if value.contains("veranda") || value.contains("terrasse") {
            return "sun-horizon"
        }
        if value.contains("jardin") || value.contains("garden") || value.contains("exterieur") {
            return "tree"
        }
        return "house"
    }
}

struct ReferenceEntityIcon: View {
    let state: EntityState?
    let shortcut: EntityShortcut
    let color: Color
    var size: CGFloat = ReferenceMenuMetrics.iconSize

    var body: some View {
        Group {
            if let custom = shortcut.trimmedIcon {
                let phosphorName = custom
                    .replacingOccurrences(of: "ph.", with: "")
                    .replacingOccurrences(of: ".fill", with: "")
                if let image = ReferenceMenuIcons.image(
                    named: phosphorName,
                    filled: custom.hasSuffix(".fill") || state?.isOn == true
                ) {
                    Image(nsImage: image)
                        .resizable()
                        .renderingMode(.template)
                        .scaledToFit()
                } else {
                    Image(systemName: validatedSymbol(custom))
                        .resizable()
                        .scaledToFit()
                }
            } else if let image = ReferenceMenuIcons.image(
                named: ReferenceMenuIcons.name(for: state),
                filled: state?.isOn == true
            ) {
                Image(nsImage: image)
                    .resizable()
                    .renderingMode(.template)
                    .scaledToFit()
            } else {
                Image(systemName: validatedSymbol(EntityPresentation.menuSymbol(for: state, shortcut: shortcut)))
                    .resizable()
                    .scaledToFit()
            }
        }
        .foregroundStyle(color)
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
