import CoreHaptics
import Foundation

@MainActor
final class IntroHaptics {
    private var engine: CHHapticEngine?
    private var player: (any CHHapticPatternPlayer)?

    func start() {
        stop()
        guard UserDefaults.standard.bool(forKey:"Haptics"),
              CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        do {
            let gain = Float(UserDefaults.standard.double(forKey:"HapticScale"))
            let engine = try CHHapticEngine()
            engine.playsHapticsOnly = true
            engine.isAutoShutdownEnabled = true
            var events = [CHHapticEvent]()
            var curves = [CHHapticParameterCurve]()
            // Soft contact, polished sweep, iris opening, then small scattered impacts.
            func roll(_ start: Double, _ duration: Double, _ strength: Float) {
                events.append(CHHapticEvent(eventType:.hapticContinuous, parameters:[
                    .init(parameterID:.hapticIntensity,value:strength*gain),
                    .init(parameterID:.hapticSharpness,value:0.24)
                ], relativeTime:start,duration:duration))
                curves.append(.init(parameterID:.hapticIntensityControl,controlPoints:[
                    .init(relativeTime:0,value:0),
                    .init(relativeTime:duration*0.69,value:1),
                    .init(relativeTime:duration,value:0),
                    .init(relativeTime:duration+0.01,value:1)
                ],relativeTime:start))
            }
            roll(0.14,0.79,0.43)
            roll(1.06,1.12,0.54)
            roll(2.84,0.79,0.94)
            roll(5.42,1.25,0.39)
            roll(7.58,1.14,0.23)
            let contacts: [(Double,Float,Float)] = [
                (0.08,0.76,0.23),(1.21,0.44,0.55),(2.73,0.84,0.64),
                (3.43,1,0.32),(3.67,0.61,0.89),(3.79,0.5,0.81),(3.94,0.41,0.9),
                (4.16,0.34,0.66),(4.45,0.26,0.72),(4.68,0.43,0.48),(4.78,0.20,0.70),(6.98,0.54,0.42),(9.66,0.34,0.23)
            ]
            for (time,force,edge) in contacts {
                events.append(CHHapticEvent(eventType:.hapticTransient,parameters:[
                    .init(parameterID:.hapticIntensity,value:force*gain),
                    .init(parameterID:.hapticSharpness,value:edge)
                ],relativeTime:time))
            }
            let pattern = try CHHapticPattern(events:events,parameterCurves:curves)
            try engine.start()
            self.engine = engine
            player = try engine.makePlayer(with:pattern)
            try player?.start(atTime:CHHapticTimeImmediate)
        } catch { stop() }
    }

    func stop() {
        try? player?.stop(atTime:CHHapticTimeImmediate)
        player = nil
        engine?.stop(completionHandler:nil)
        engine = nil
    }
}
