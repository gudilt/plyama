import Foundation

/// Превращает звук в число 0…1: насколько сильно сейчас бьёт бас.
struct BeatMeter {
    private var lp1: Float = 0, lp2: Float = 0
    private var average: Float = 0, peak: Float = 0
    private(set) var level: Float = 0

    /// Моно-отсчёты одного куска звука.
    mutating func feed(_ samples: UnsafeBufferPointer<Float>, stride: Int, rate: Float) -> Float {
        let n = samples.count / stride
        guard n > 0 else { return level }
        let k = 1 - exp(-2 * Float.pi * 140 / rate)   // всё выше ~140 Гц срезаем
        var bass: Float = 0, full: Float = 0
        var i = 0
        while i < samples.count {
            let x = samples[i]
            lp1 += k * (x - lp1); lp2 += k * (lp1 - lp2)
            bass += lp2 * lp2; full += x * x
            i += stride
        }
        let loud = (bass / Float(n)).squareRoot() + 0.15 * (full / Float(n)).squareRoot()
        let dt = Float(n) / rate
        // Подстраиваемся под громкость трека: тихий и громкий качают одинаково.
        average += (loud - average) * (1 - exp(-dt / 1.5))
        peak = max(loud, peak * exp(-dt / 5))
        let span = max(peak - average * 0.8, 1e-5)
        let hit = peak < 1e-4 ? 0 : min(1, max(0, (loud - average * 0.8) / span))
        // Быстро вверх, мягко вниз, чтобы било в такт, но не дёргалось.
        level += (hit - level) * (1 - exp(-dt / (hit > level ? 0.03 : 0.16)))
        return level
    }
}
